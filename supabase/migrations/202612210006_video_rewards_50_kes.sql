-- Nova Hub: reduce Kenya YouTube and TikTok video rewards to KES 50.
-- Run this as a NEW QUERY in Supabase SQL Editor.
-- Existing claims and wallet transactions are intentionally left unchanged.

insert into public.video_task_rewards
  (task_key, country, currency, reward_amount, is_active, updated_at)
values
  ('youtube', 'Kenya', 'KES', 50.00, true, now()),
  ('tiktok', 'Kenya', 'KES', 50.00, true, now())
on conflict (task_key, country, currency)
do update set
  reward_amount = excluded.reward_amount,
  is_active = true,
  updated_at = now();

-- Verify the two active Kenya rates.
select task_key, country, currency, reward_amount, is_active
from public.video_task_rewards
where task_key in ('youtube', 'tiktok')
  and country = 'Kenya'
  and upper(currency) = 'KES'
order by task_key;
