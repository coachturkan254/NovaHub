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

  select p.country, upper(coalesce(p.currency, 'KES'))
  into v_country, v_currency
  from public.profiles p
  where p.id = auth.uid() and p.account_status = 'active';

  if v_country is null then raise exception 'Your active profile country is required.'; end if;

  select r.reward_amount into v_amount
  from public.hotel_review_rewards r
  where lower(r.country) = lower(v_country)
    and upper(r.currency) = v_currency
    and r.is_active = true;

  if v_amount is null or v_amount <= 0 then
    raise exception 'Hotel Reviews rewards have not yet been configured for your country.';
  end if;

  insert into public.wallet_transactions(
    user_id, wallet_type, transaction_type, amount, currency,
    description, reference_id, idempotency_key
  )
  values (
    auth.uid(), 'hotel_reviews', 'task_reward', v_amount, v_currency,
    'Hotel review writing reward', v_submission.id,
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

-- Initial hotel catalogue. Images are representative property/hospitality photos.
insert into public.hotel_review_hotels(hotel_name,location,description,image_url,display_order)
select v.hotel_name,v.location,v.description,v.image_url,v.display_order
from (values
 ('Sarova Stanley','Nairobi, Kenya','A historic luxury hotel in the heart of Nairobi, known for its classic city-centre setting. It offers dining, meeting facilities and convenient access to central business and cultural attractions.','https://images.unsplash.com/photo-1566073771259-6a8506099945?w=1200',1),
 ('Villa Rosa Kempinski','Westlands, Nairobi, Kenya','A luxury hotel in the Westlands area with elegant rooms, restaurants and wellness facilities. Its location makes it convenient for business visits, shopping and exploring Nairobi.','https://images.unsplash.com/photo-1571896349842-33c89424de2d?w=1200',2),
 ('Fairmont The Norfolk','Nairobi, Kenya','A landmark Nairobi hotel with a long history and landscaped gardens. The property combines heritage character with restaurants, event spaces and access to the city centre.','https://images.unsplash.com/photo-1542314831-068cd1dbfeeb?w=1200',3),
 ('Nairobi Serena Hotel','Nairobi, Kenya','A well-known upscale hotel near central Nairobi, featuring gardens, restaurants and conference facilities. It is positioned for both city stays and business travel.','https://images.unsplash.com/photo-1564501049412-61c2a3083791?w=1200',4),
 ('Radisson Blu Hotel Nairobi','Upper Hill, Nairobi, Kenya','A contemporary hotel in Nairobi’s Upper Hill business district. It offers guest rooms, dining, meeting facilities and access to major corporate offices.','https://images.unsplash.com/photo-1582719508461-905c673771fd?w=1200',5),
 ('Eka Hotel Nairobi','Mombasa Road, Nairobi, Kenya','A modern hotel along Mombasa Road, convenient for access between the airport and Nairobi city. Facilities include dining, meeting spaces and accommodation for business and leisure visitors.','https://images.unsplash.com/photo-1566665797739-1674de7a421a?w=1200',6),
 ('Ole-Sereni Hotel','Near Nairobi National Park, Nairobi, Kenya','A city hotel overlooking the Nairobi National Park area. Its setting offers a distinctive blend of urban convenience and views towards the park landscape.','https://images.unsplash.com/photo-1578683010236-d716f9a3f461?w=1200',7),
 ('Trademark Hotel','Village Market, Gigiri, Nairobi, Kenya','A stylish hotel located within the Village Market complex in Gigiri. Guests have convenient access to shops, restaurants and nearby diplomatic and business districts.','https://images.unsplash.com/photo-1590490360182-c33d57733427?w=1200',8),
 ('PrideInn Azure Hotel','Westlands, Nairobi, Kenya','A contemporary hotel in Westlands with accommodation, dining and event facilities. Its location provides access to Nairobi’s shopping, restaurants and business areas.','https://images.unsplash.com/photo-1596436889106-be35e843f974?w=1200',9),
 ('Giraffe Manor','Langata, Nairobi, Kenya','A distinctive boutique property in a leafy Nairobi suburb, widely known for its giraffe conservation setting. The experience is closely associated with the surrounding sanctuary and heritage-style house.','https://images.unsplash.com/photo-1611892440504-42a792e24d32?w=1200',10),
 ('Sarova Whitesands Beach Resort & Spa','Bamburi Beach, Mombasa, Kenya','A beachfront resort on the Kenyan coast with pools, restaurants and leisure facilities. It is positioned for beach holidays and coastal activities near Mombasa.','https://images.unsplash.com/photo-1575429198097-0414ec08e8cd?w=1200',11),
 ('Leopard Beach Resort & Spa','Diani Beach, Kwale, Kenya','A resort set along Diani Beach on Kenya’s south coast. The property offers beach access, gardens, dining and facilities suited to relaxed coastal stays.','https://images.unsplash.com/photo-1573843981267-be1999ff37cd?w=1200',12),
 ('Diani Reef Beach Resort & Spa','Diani Beach, Kwale, Kenya','A coastal resort on Diani Beach with ocean-facing accommodation, swimming pools and dining options. Its location provides access to the area’s white-sand shoreline.','https://images.unsplash.com/photo-1571896349842-33c89424de2d?w=1200',13),
 ('Voyager Beach Resort','Nyali, Mombasa, Kenya','A themed beachfront resort in Nyali, Mombasa, known for its family-friendly atmosphere and ocean setting. It offers pools, dining and access to the north coast beach area.','https://images.unsplash.com/photo-1540541338287-41700207dee6?w=1200',14),
 ('The Great Rift Valley Lodge & Golf Resort','Naivasha, Nakuru County, Kenya','A resort overlooking the Great Rift Valley near Lake Naivasha. The property is associated with scenic views, golf, outdoor activities and a quieter getaway setting.','https://images.unsplash.com/photo-1519821172141-b5d8d2d4f1d2?w=1200',15)
) as v(hotel_name,location,description,image_url,display_order)
where not exists (
  select 1 from public.hotel_review_hotels h where lower(h.hotel_name)=lower(v.hotel_name)
);
