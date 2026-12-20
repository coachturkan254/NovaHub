-- NovaHub Hotel Reviews: 50-word submission unlocks an immediate reward claim.
-- Run this as a NEW QUERY in Supabase SQL Editor.

create table if not exists public.hotel_review_hotels (
  id uuid primary key default gen_random_uuid(),
  hotel_name text not null,
  location text not null,
  description text not null,
  image_url text,
  is_active boolean not null default true,
  display_order integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.hotel_review_rewards (
  country text not null,
  currency text not null,
  reward_amount numeric(12,2) not null default 0 check (reward_amount >= 0),
  is_active boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (country, currency)
);

create table if not exists public.hotel_review_submissions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  hotel_id uuid not null references public.hotel_review_hotels(id),
  rating integer check (rating between 1 and 5),
  review_text text not null,
  claimed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (user_id, hotel_id),
  constraint hotel_review_minimum_text check (length(trim(review_text)) > 0)
);

create index if not exists hotel_review_submissions_user_idx
  on public.hotel_review_submissions(user_id, created_at desc);

alter table public.hotel_review_hotels enable row level security;
alter table public.hotel_review_rewards enable row level security;
alter table public.hotel_review_submissions enable row level security;

drop policy if exists "Members can read active hotel listings" on public.hotel_review_hotels;
create policy "Members can read active hotel listings"
  on public.hotel_review_hotels for select to authenticated using (is_active = true);

drop policy if exists "Admins can manage hotel listings" on public.hotel_review_hotels;
create policy "Admins can manage hotel listings"
  on public.hotel_review_hotels for all to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()))
  with check (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

drop policy if exists "Members can read active hotel rewards" on public.hotel_review_rewards;
create policy "Members can read active hotel rewards"
  on public.hotel_review_rewards for select to authenticated using (is_active = true);

drop policy if exists "Admins can manage hotel rewards" on public.hotel_review_rewards;
create policy "Admins can manage hotel rewards"
  on public.hotel_review_rewards for all to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()))
  with check (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

drop policy if exists "Members can read their hotel submissions" on public.hotel_review_submissions;
create policy "Members can read their hotel submissions"
  on public.hotel_review_submissions for select to authenticated using (user_id = auth.uid());

drop policy if exists "Members can create their hotel submissions" on public.hotel_review_submissions;
create policy "Members can create their hotel submissions"
  on public.hotel_review_submissions for insert to authenticated
  with check (
    user_id = auth.uid()
    and exists (
      select 1 from public.profiles p
      where p.id = auth.uid() and p.account_status = 'active'
    )
    and exists (
      select 1 from public.hotel_review_hotels h
      where h.id = hotel_id and h.is_active = true
    )
  );

create or replace function public.claim_hotel_review_reward(p_submission_id uuid)
returns table(reward_amount numeric, currency text, wallet_type text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_submission public.hotel_review_submissions%rowtype;
  v_country text;
  v_currency text;
  v_amount numeric(12,2);
  v_words integer;
begin
  if auth.uid() is null then raise exception 'Please sign in again.'; end if;

  select * into v_submission
  from public.hotel_review_submissions
  where id = p_submission_id and user_id = auth.uid()
  for update;

  if not found then raise exception 'Hotel review submission not found.'; end if;
  if v_submission.claimed_at is not null then raise exception 'Reward already claimed for this hotel review.'; end if;

  v_words := cardinality(regexp_split_to_array(trim(v_submission.review_text), E'\\s+'));
  if v_words < 50 then raise exception 'Please write at least 50 words before claiming your reward.'; end if;

  if not exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.account_status = 'active'
  ) then
    raise exception 'Your account must be active to claim a reward.';
  end if;

  -- One worldwide rate: every eligible hotel review pays KES 150.
  select r.reward_amount, upper(r.currency)
  into v_amount, v_currency
  from public.hotel_review_rewards r
  where upper(r.country) = 'GLOBAL'
    and upper(r.currency) = 'KES'
    and r.is_active = true;

  if v_amount is null or v_amount <= 0 then
    raise exception 'The worldwide Hotel Reviews reward has not been configured.';
  end if;

  insert into public.wallet_transactions(
    user_id, wallet_type, transaction_type, amount, currency,
    description, idempotency_key
  )
  values (
    auth.uid(), 'hotel_reviews', 'task_reward', v_amount, v_currency,
    'Hotel review writing reward',
    'hotel_review_reward:' || v_submission.id::text
  )
  on conflict (idempotency_key) do nothing;

  if not found then raise exception 'Reward already claimed for this hotel review.'; end if;

  insert into public.wallet_accounts(user_id, wallet_type, balance, currency)
  values (auth.uid(), 'hotel_reviews', v_amount, v_currency)
  on conflict (user_id, wallet_type)
  do update set balance = public.wallet_accounts.balance + excluded.balance,
                currency = excluded.currency,
                updated_at = now();

  update public.hotel_review_submissions
  set claimed_at = now()
  where id = v_submission.id;

  return query select v_amount, v_currency, 'hotel_reviews'::text;
end;
$$;

revoke all on function public.claim_hotel_review_reward(uuid) from public, anon;
grant execute on function public.claim_hotel_review_reward(uuid) to authenticated;

-- Allow members to correct an unclaimed draft if reward configuration needs attention.
drop policy if exists "Members can update their unclaimed hotel submissions" on public.hotel_review_submissions;
create policy "Members can update their unclaimed hotel submissions"
  on public.hotel_review_submissions for update to authenticated
  using (user_id = auth.uid() and claimed_at is null)
  with check (user_id = auth.uid() and claimed_at is null);

-- One worldwide reward rate: KES 150 per eligible review, regardless of member country.
insert into public.hotel_review_rewards(country,currency,reward_amount,is_active)
values ('GLOBAL','KES',150,true)
on conflict (country,currency)
do update set reward_amount=excluded.reward_amount,
              is_active=true,
              updated_at=now();

-- Initial international hotel catalogue. Descriptions are neutral listing summaries.
insert into public.hotel_review_hotels(hotel_name,location,description,image_url,display_order)
select v.hotel_name,v.location,v.description,v.image_url,v.display_order
from (values
 ('Sarova Stanley','Nairobi, Kenya','A historic luxury hotel in the heart of Nairobi, known for its classic city-centre setting. It offers dining, meeting facilities and convenient access to central business and cultural attractions.','https://images.unsplash.com/photo-1566073771259-6a8506099945?w=1200',1),
 ('Villa Rosa Kempinski','Nairobi, Kenya','A luxury hotel in Nairobi’s Westlands area with elegant rooms, restaurants and wellness facilities. Its location makes it convenient for business visits, shopping and exploring the city.','https://images.unsplash.com/photo-1571896349842-33c89424de2d?w=1200',2),
 ('Fairmont The Norfolk','Nairobi, Kenya','A landmark Nairobi hotel with a long history and landscaped gardens. The property combines heritage character with restaurants, event spaces and access to the city centre.','https://images.unsplash.com/photo-1542314831-068cd1dbfeeb?w=1200',3),
 ('The Grand Palm Hotel Casino Convention Resort','Gaborone, Botswana','A large resort and conference property in Gaborone. It features accommodation, dining, leisure facilities and event spaces for business and holiday visitors.','https://images.unsplash.com/photo-1564501049412-61c2a3083791?w=1200',4),
 ('Cape Grace','Cape Town, South Africa','A luxury waterfront hotel at the V&A Waterfront in Cape Town. Its setting offers views of the marina and Table Mountain, with restaurants and access to nearby attractions.','https://images.unsplash.com/photo-1582719508461-905c673771fd?w=1200',5),
 ('The Oyster Box','Umhlanga, South Africa','A well-known seaside hotel overlooking the Indian Ocean near Durban. The property is recognised for its coastal setting, dining venues and classic hospitality style.','https://images.unsplash.com/photo-1566665797739-1674de7a421a?w=1200',6),
 ('Mövenpick Hotel Mansour Eddahbi','Marrakech, Morocco','A contemporary hotel in Marrakech near the city’s convention district and gardens. It offers accommodation, restaurants, pools and facilities for meetings and leisure stays.','https://images.unsplash.com/photo-1578683010236-d716f9a3f461?w=1200',7),
 ('The Nile Ritz-Carlton','Cairo, Egypt','A luxury hotel beside the Nile in central Cairo, close to major cultural landmarks. It offers river and city views, dining venues and extensive guest facilities.','https://images.unsplash.com/photo-1590490360182-c33d57733427?w=1200',8),
 ('Hilton Zanzibar Nungwi Resort','Nungwi, Zanzibar, Tanzania','A beachfront resort on the northern coast of Zanzibar. The property offers ocean views, swimming pools, restaurants and access to the island’s beaches.','https://images.unsplash.com/photo-1596436889106-be35e843f974?w=1200',9),
 ('Four Seasons Resort Seychelles','Mahé, Seychelles','A luxury resort set among tropical hills above Petite Anse beach on Mahé. Villas, ocean views and beach access are central features of the property.','https://images.unsplash.com/photo-1611892440504-42a792e24d32?w=1200',10),
 ('Marina Bay Sands','Singapore','A prominent integrated hotel and resort in Singapore’s Marina Bay district. It is known for its distinctive architecture, dining, shopping and rooftop attractions.','https://images.unsplash.com/photo-1575429198097-0414ec08e8cd?w=1200',11),
 ('The Taj Mahal Palace','Mumbai, India','A historic luxury hotel overlooking the Gateway of India and Mumbai harbour. The property combines heritage architecture with restaurants and extensive guest services.','https://images.unsplash.com/photo-1573843981267-be1999ff37cd?w=1200',12),
 ('Burj Al Arab Jumeirah','Dubai, United Arab Emirates','An iconic luxury hotel on its own island off the Dubai coastline. Its sail-shaped design, suites and high-end dining make it a distinctive part of the city skyline.','https://images.unsplash.com/photo-1571896349842-33c89424de2d?w=1200',13),
 ('The Ritz London','London, United Kingdom','A renowned luxury hotel in Piccadilly, central London. It is associated with traditional service, elegant interiors, afternoon tea and convenient access to major city attractions.','https://images.unsplash.com/photo-1540541338287-41700207dee6?w=1200',14),
 ('Fairmont Banff Springs','Banff, Alberta, Canada','A historic resort set in the Canadian Rockies near Banff National Park. Its mountain setting, golf, spa and outdoor recreation make it a destination for year-round visitors.','https://images.unsplash.com/photo-1519821172141-b5d8d2d4f1d2?w=1200',15)
) as v(hotel_name,location,description,image_url,display_order)
where not exists (
  select 1 from public.hotel_review_hotels h where lower(h.hotel_name)=lower(v.hotel_name)
);
