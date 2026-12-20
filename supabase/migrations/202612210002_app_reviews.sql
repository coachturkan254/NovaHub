-- NovaHub App Reviews: one honest app review per app, 30-word minimum, KES 50 reward.
-- Run this as a NEW QUERY in Supabase SQL Editor after the dashboard deployment.

create table if not exists public.app_review_apps (
  id uuid primary key default gen_random_uuid(),
  app_name text not null unique,
  description text not null,
  icon_url text,
  is_active boolean not null default true,
  display_order integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.app_review_rewards (
  country text not null,
  currency text not null,
  reward_amount numeric(12,2) not null default 0 check (reward_amount >= 0),
  is_active boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (country, currency)
);

create table if not exists public.app_review_submissions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  app_id uuid not null references public.app_review_apps(id),
  rating integer check (rating between 1 and 5),
  review_text text not null,
  claimed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (user_id, app_id),
  constraint app_review_minimum_text check (length(trim(review_text)) > 0)
);

create index if not exists app_review_submissions_user_idx
  on public.app_review_submissions(user_id, created_at desc);

alter table public.app_review_apps enable row level security;
alter table public.app_review_rewards enable row level security;
alter table public.app_review_submissions enable row level security;

drop policy if exists "Members can read active app listings" on public.app_review_apps;
create policy "Members can read active app listings"
  on public.app_review_apps for select to authenticated using (is_active = true);

drop policy if exists "Admins can manage app listings" on public.app_review_apps;
create policy "Admins can manage app listings"
  on public.app_review_apps for all to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()))
  with check (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

drop policy if exists "Members can read active app rewards" on public.app_review_rewards;
create policy "Members can read active app rewards"
  on public.app_review_rewards for select to authenticated using (is_active = true);

drop policy if exists "Admins can manage app rewards" on public.app_review_rewards;
create policy "Admins can manage app rewards"
  on public.app_review_rewards for all to authenticated
  using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()))
  with check (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

drop policy if exists "Members can read their app submissions" on public.app_review_submissions;
create policy "Members can read their app submissions"
  on public.app_review_submissions for select to authenticated using (user_id = auth.uid());

drop policy if exists "Members can create their app submissions" on public.app_review_submissions;
create policy "Members can create their app submissions"
  on public.app_review_submissions for insert to authenticated
  with check (
    user_id = auth.uid()
    and exists (
      select 1 from public.profiles p
      where p.id = auth.uid() and p.account_status = 'active'
    )
    and exists (
      select 1 from public.app_review_apps a
      where a.id = app_id and a.is_active = true
    )
  );

drop policy if exists "Members can update their unclaimed app submissions" on public.app_review_submissions;
create policy "Members can update their unclaimed app submissions"
  on public.app_review_submissions for update to authenticated
  using (user_id = auth.uid() and claimed_at is null)
  with check (user_id = auth.uid() and claimed_at is null);

create or replace function public.claim_app_review_reward(p_submission_id uuid)
returns table(reward_amount numeric, currency text, wallet_type text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_submission public.app_review_submissions%rowtype;
  v_amount numeric(12,2);
  v_currency text;
  v_words integer;
begin
  if auth.uid() is null then raise exception 'Please sign in again.'; end if;

  select * into v_submission
  from public.app_review_submissions
  where id = p_submission_id and user_id = auth.uid()
  for update;

  if not found then raise exception 'App review submission not found.'; end if;
  if v_submission.claimed_at is not null then raise exception 'Reward already claimed for this app.'; end if;

  v_words := cardinality(regexp_split_to_array(trim(v_submission.review_text), E'\\s+'));
  if v_words < 30 then raise exception 'Please write at least 30 words before claiming your reward.'; end if;

  if not exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.account_status = 'active'
  ) then
    raise exception 'Your account must be active to claim a reward.';
  end if;

  select r.reward_amount, upper(r.currency)
    into v_amount, v_currency
  from public.app_review_rewards r
  where upper(r.country) = 'GLOBAL'
    and upper(r.currency) = 'KES'
    and r.is_active = true;

  if v_amount is null or v_amount <= 0 then
    raise exception 'The worldwide App Reviews reward has not been configured.';
  end if;

  insert into public.wallet_transactions(
    user_id, wallet_type, transaction_type, amount, currency,
    description, idempotency_key
  )
  values (
    auth.uid(), 'app_reviews', 'task_reward', v_amount, v_currency,
    'App review writing reward',
    'app_review_reward:' || v_submission.id::text
  )
  on conflict (idempotency_key) do nothing;

  if not found then raise exception 'Reward already claimed for this app.'; end if;

  insert into public.wallet_accounts(user_id, wallet_type, balance, currency)
  values (auth.uid(), 'app_reviews', v_amount, v_currency)
  on conflict (user_id, wallet_type)
  do update set balance = public.wallet_accounts.balance + excluded.balance,
                currency = excluded.currency,
                updated_at = now();

  update public.app_review_submissions
  set claimed_at = now()
  where id = v_submission.id;

  return query select v_amount, v_currency, 'app_reviews'::text;
end;
$$;

revoke all on function public.claim_app_review_reward(uuid) from public, anon;
grant execute on function public.claim_app_review_reward(uuid) to authenticated;

insert into public.app_review_rewards(country,currency,reward_amount,is_active)
values ('GLOBAL','KES',50,true)
on conflict (country,currency)
do update set reward_amount=excluded.reward_amount,
              is_active=true,
              updated_at=now();

insert into public.app_review_apps(app_name,description,icon_url,display_order)
values
('TikTok','TikTok is a short-form video platform where people create and discover videos. Its feed recommends clips based on viewing interests and interactions. Users can also follow creators, comment and share content.','https://cdn.simpleicons.org/tiktok',1),
('YouTube','YouTube is a video-sharing platform for watching and publishing content. It includes channels, subscriptions, playlists, live streams and Shorts. People use it for entertainment, tutorials, music and learning.','https://cdn.simpleicons.org/youtube',2),
('Google','Google provides a search engine that helps people find websites, images, news and answers. It also offers tools and services connected to a Google Account. Search results can be refined using keywords, filters and other options.','https://cdn.simpleicons.org/google',3),
('Google Chrome','Google Chrome is a web browser for visiting websites and using online services. It supports tabs, bookmarks, extensions and synchronisation across signed-in devices. Its privacy and security settings help users manage browsing data and permissions.','https://cdn.simpleicons.org/googlechrome',4),
('WhatsApp','WhatsApp is a messaging app for sending messages and sharing media. It supports voice and video calls, group chats and status updates. Users can communicate with individuals and communities over an internet connection.','https://cdn.simpleicons.org/whatsapp',5),
('Instagram','Instagram is a social platform for sharing photos, videos and Stories. It includes Reels, direct messages, profiles and creator tools. Users can follow accounts and explore content selected around their interests.','https://cdn.simpleicons.org/instagram',6),
('Facebook','Facebook is a social networking platform for connecting with people and communities. It includes feeds, groups, pages, Marketplace and messaging features. Users can share updates, photos, videos and event information.','https://cdn.simpleicons.org/facebook',7),
('Facebook Messenger','Messenger is a messaging service for conversations with friends, family and groups. It supports text, photo sharing, voice messages and audio or video calls. Some features connect with Facebook and other Meta services.','https://cdn.simpleicons.org/messenger',8),
('Telegram','Telegram is a cloud-based messaging app for individual and group conversations. It supports channels, large groups, file sharing and multi-device access. Users can also customise chats with bots, stickers and privacy controls.','https://cdn.simpleicons.org/telegram',9),
('Snapchat','Snapchat is a social app focused on sharing photos and short videos. It offers camera lenses, Stories, chats and other creative tools. Many messages and Snaps are designed around temporary sharing settings.','https://cdn.simpleicons.org/snapchat',10),
('X','X is a social platform for posting short updates and joining public conversations. Users can follow accounts, reply, repost and share media. Its timeline and discovery features surface discussions around current topics.','https://cdn.simpleicons.org/x',11),
('Gmail','Gmail is an email service for sending, receiving and organising messages. It includes search, labels, spam filtering and integration with other Google services. Users can manage multiple accounts and attachments from supported devices.','https://cdn.simpleicons.org/gmail',12),
('Google Maps','Google Maps helps people find places and plan journeys. It provides maps, directions, location details and information about many businesses. Depending on the area, it can also show traffic, public transport and walking routes.','https://cdn.simpleicons.org/googlemaps',13),
('Spotify','Spotify is an audio streaming service for music, podcasts and other audio content. Users can search for artists, albums, playlists and shows. It offers personalised recommendations and listening options that vary by plan and region.','https://cdn.simpleicons.org/spotify',14),
('Netflix','Netflix is a subscription streaming service for films, series and documentaries. Its catalogue includes productions from different countries and genres. Users can browse recommendations, manage profiles and stream on supported devices.','https://cdn.simpleicons.org/netflix',15),
('Zoom','Zoom is a communications platform commonly used for online meetings and webinars. It supports video, audio, screen sharing, chat and meeting scheduling. Organisations and individuals use it for remote work, classes and group discussions.','https://cdn.simpleicons.org/zoom',16),
('Pinterest','Pinterest is a visual discovery platform for finding and saving ideas. Users collect Pins into boards covering interests such as recipes, fashion, design and travel. Search and recommendations help people explore related inspiration.','https://cdn.simpleicons.org/pinterest',17),
('LinkedIn','LinkedIn is a professional networking platform for careers and workplace connections. Members can create profiles, connect with colleagues, follow organisations and explore job opportunities. It also hosts professional posts, articles and learning content.','https://cdn.simpleicons.org/linkedin',18),
('CapCut','CapCut is a video-editing app used to create and refine short videos. It includes editing tools such as trimming, transitions, text, effects and audio features. Available tools can vary by device, version and region.','https://cdn.simpleicons.org/capcut',19),
('ChatGPT','ChatGPT is an AI assistant for asking questions, exploring ideas and working with text. It can help with explanations, drafting, brainstorming and other supported tasks. Its responses should be checked when accuracy is important.','https://cdn.simpleicons.org/openai',20)
on conflict (app_name) do update
set description=excluded.description,
    icon_url=excluded.icon_url,
    display_order=excluded.display_order;
