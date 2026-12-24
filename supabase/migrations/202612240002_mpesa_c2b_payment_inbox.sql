-- NovaHub: secure storage for Safaricom C2B v2 confirmation events.
-- The callback is intentionally not enough to activate an account. A member must
-- submit the exact M-Pesa receipt code; a later server-side matcher will verify it.

create table if not exists public.mpesa_c2b_payments (
  id uuid primary key default gen_random_uuid(),
  trans_id text not null unique,
  trans_amount numeric(14,2) not null check (trans_amount > 0),
  business_shortcode text not null,
  trans_time text,
  bill_ref_number text,
  invoice_number text,
  masked_msisdn text,
  first_name text,
  middle_name text,
  last_name text,
  raw_payload jsonb not null default '{}'::jsonb,
  received_at timestamptz not null default now(),
  matched_user_id uuid references public.profiles(id) on delete set null,
  matched_at timestamptz,
  processing_status text not null default 'unmatched'
    check (processing_status in ('unmatched','matched','duplicate','review'))
);

create index if not exists mpesa_c2b_payments_received_at_idx
  on public.mpesa_c2b_payments (received_at desc);

create index if not exists mpesa_c2b_payments_status_idx
  on public.mpesa_c2b_payments (processing_status, received_at desc);

alter table public.mpesa_c2b_payments enable row level security;

revoke all on table public.mpesa_c2b_payments from anon, authenticated;
grant all on table public.mpesa_c2b_payments to service_role;
