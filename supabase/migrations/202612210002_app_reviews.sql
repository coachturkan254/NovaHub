-- NovaHub App Reviews: one honest app review per app, 30-word minimum, KES 50 reward.
-- icon_url values use the apps' App Store icon artwork (not generic brand-symbol SVGs).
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
('TikTok','TikTok is a short-form video platform where people create and discover videos. Its feed recommends clips based on viewing interests and interactions. Users can also follow creators, comment and share content.','https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/7c/51/a5/7c51a528-3204-0598-d629-2d23004a5160/TikTok_AppIcon26-0-0-1x_U007epad-0-1-0-85-220.png/1024x1024bb.jpg',1),
('YouTube','YouTube is a video-sharing platform for watching and publishing content. It includes channels, subscriptions, playlists, live streams and Shorts. People use it for entertainment, tutorials, music and learning.','https://is1-ssl.mzstatic.com/image/thumb/Purple211/v4/4f/cb/7e/4fcb7e91-05c8-ec7f-31da-8594e37a755e/logo_youtube_2024_q4_color-0-0-1x_U007emarketing-0-0-0-7-0-0-0-85-220.png/1024x1024bb.jpg',2),
('Google','Google provides a search engine that helps people find websites, images, news and answers. It also offers tools and services connected to a Google Account. Search results can be refined using keywords, filters and other options.','https://appicon.lumiora.ai/api/apps/google-284815942/image?download=1&format=png&size=1024',3),
('Google Chrome','Google Chrome is a web browser for visiting websites and using online services. It supports tabs, bookmarks, extensions and synchronisation across signed-in devices. Its privacy and security settings help users manage browsing data and permissions.','https://is1-ssl.mzstatic.com/image/thumb/Purple211/v4/84/f7/78/84f778d8-131e-7ce0-fa6b-c3e58f598e68/AppIcon-0-0-1x_U007epad-0-0-0-1-0-0-sRGB-85-220.png/512x512bb.jpg',4),
('WhatsApp','WhatsApp is a messaging app for sending messages and sharing media. It supports voice and video calls, group chats and status updates. Users can communicate with individuals and communities over an internet connection.','https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/75/67/3d/75673d46-c5ba-cdd3-ad05-8b7e08f5ae4e/AppIcon-0-0-1x_U007epad-0-0-0-1-0-0-sRGB-0-85-220.png/1024x1024bb.jpg',5),
('Instagram','Instagram is a social platform for sharing photos, videos and Stories. It includes Reels, direct messages, profiles and creator tools. Users can follow accounts and explore content selected around their interests.','https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/02/ea/cf/02eacff0-6769-c3ce-9b3f-5289af4b24e8/Prod-0-0-1x_U007epad-0-1-0-85-220.png/1024x1024bb.jpg',6),
('Facebook','Facebook is a social networking platform for connecting with people and communities. It includes feeds, groups, pages, Marketplace and messaging features. Users can share updates, photos, videos and event information.','https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/18/01/32/18013282-d004-b680-4fdf-e8743f570bce/Icon-Production-0-0-1x_U007epad-0-1-0-sRGB-85-220.png/1024x1024bb.jpg',7),
('Facebook Messenger','Messenger is a messaging service for conversations with friends, family and groups. It supports text, photo sharing, voice messages and audio or video calls. Some features connect with Facebook and other Meta services.','https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/eb/6b/21/eb6b21f3-5575-81a4-5c6d-d62350dd3ef3/AppIcon-0-0-1x_U007epad-0-1-0-sRGB-85-220.png/1024x1024bb.jpg',8),
('Telegram','Telegram is a cloud-based messaging app for individual and group conversations. It supports channels, large groups, file sharing and multi-device access. Users can also customise chats with bots, stickers and privacy controls.','https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/47/eb/23/47eb2348-e809-32b7-ff02-446dd3dc743c/Telegram-0-0-1x_U007epad-0-1-0-sRGB-85-220.png/1024x1024bb.jpg',9),
('Snapchat','Snapchat is a social app focused on sharing photos and short videos. It offers camera lenses, Stories, chats and other creative tools. Many messages and Snaps are designed around temporary sharing settings.','https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/70/14/89/701489bc-6df1-160b-5c1d-92ed291c9574/AppIcon-0-0-1x_U007epad-0-1-0-85-220.png/1024x1024bb.jpg',10),
('X','X is a social platform for posting short updates and joining public conversations. Users can follow accounts, reply, repost and share media. Its timeline and discovery features surface discussions around current topics.','https://is1-ssl.mzstatic.com/image/thumb/Purple211/v4/8c/34/3c/8c343cb1-af3c-28ec-19be-f5ebb0e4d385/ProductionAppIcon-0-0-1x_U007emarketing-0-8-0-0-0-85-220.png/512x512bb.jpg',11),
('Gmail','Gmail is an email service for sending, receiving and organising messages. It includes search, labels, spam filtering and integration with other Google services. Users can manage multiple accounts and attachments from supported devices.','https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/97/11/ff/9711ffb7-e099-6d43-7813-faac3d8f1a4d/gmail_2026_ios-0-0-1x_U007epad-0-0-0-1-0-0-sRGB-0-0-85-220.png/1024x1024bb.jpg',12),
('Google Maps','Google Maps helps people find places and plan journeys. It provides maps, directions, location details and information about many businesses. Depending on the area, it can also show traffic, public transport and walking routes.','https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/06/26/aa/0626aaa5-0c1b-d7b7-598e-e2cb8a1f8523/maps_2025-0-0-1x_U007epad-0-0-0-1-0-0-sRGB-0-0-85-220.png/1024x1024bb.jpg',13),
('Spotify','Spotify is an audio streaming service for music, podcasts and other audio content. Users can search for artists, albums, playlists and shows. It offers personalised recommendations and listening options that vary by plan and region.','https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/d0/5c/0b/d05c0bcb-1d14-bf33-c74e-11518d8f245c/AppIcon-0-0-1x_U007epad-0-1-0-0-sRGB-85-220.png/1024x1024bb.jpg',14),
('Netflix','Netflix is a subscription streaming service for films, series and documentaries. Its catalogue includes productions from different countries and genres. Users can browse recommendations, manage profiles and stream on supported devices.','https://appicon.lumiora.ai/api/apps/netflix-363590051/image?download=1&format=png&size=1024',15),
('Zoom','Zoom is a communications platform commonly used for online meetings and webinars. It supports video, audio, screen sharing, chat and meeting scheduling. Organisations and individuals use it for remote work, classes and group discussions.','https://is1-ssl.mzstatic.com/image/thumb/Purple211/v4/03/21/f8/0321f85f-0dbd-e965-164f-0b9265ad4d52/AppIcon-0-0-1x_U007epad-0-1-0-0-85-220.png/1024x1024bb.png',16),
('Pinterest','Pinterest is a visual discovery platform for finding and saving ideas. Users collect Pins into boards covering interests such as recipes, fashion, design and travel. Search and recommendations help people explore related inspiration.','https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/9e/1d/0a/9e1d0af3-6e12-0563-c548-a5783f6fac18/AppIcon-0-0-1x_U007epad-0-1-0-0-0-85-220.png/1024x1024bb.png',17),
('LinkedIn','LinkedIn is a professional networking platform for careers and workplace connections. Members can create profiles, connect with colleagues, follow organisations and explore job opportunities. It also hosts professional posts, articles and learning content.','https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/c6/11/39/c61139de-74e6-2017-cf6c-f8b2faada08a/AppIcon-0-0-1x_U007emarketing-0-8-0-85-220.png/1024x1024bb.png',18),
('CapCut','CapCut is a video-editing app used to create and refine short videos. It includes editing tools such as trimming, transitions, text, effects and audio features. Available tools can vary by device, version and region.','https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/bb/37/1f/bb371fbb-68b3-a368-186d-947bfad8e540/AppIcon-0-0-1x_U007emarketing-0-8-0-85-220.png/1024x1024bb.png',19),
('ChatGPT','ChatGPT is an AI assistant for asking questions, exploring ideas and working with text. It can help with explanations, drafting, brainstorming and other supported tasks. Its responses should be checked when accuracy is important.','https://appicon.lumiora.ai/api/apps/chatgpt-6448311069/image?download=1&format=png&size=1024',20)
on conflict (app_name) do update
set description=excluded.description,
    icon_url=excluded.icon_url,
    display_order=excluded.display_order;
