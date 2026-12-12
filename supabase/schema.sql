-- PROJECT GALAXY · Supabase/PostgreSQL schema
-- Ejecutar completo en Supabase Dashboard > SQL Editor después de cada actualización del esquema.
-- Es idempotente para objetos y políticas; conserva los datos de negocio y limpia
-- únicamente chats de reuniones finalizadas, según la política de retención.

begin;

create extension if not exists pgcrypto;
create extension if not exists citext;
create extension if not exists supabase_vault with schema vault;
do $$ begin
  create extension if not exists pg_cron;
exception when insufficient_privilege or feature_not_supported or undefined_file then null;
end $$;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null check (char_length(name) between 2 and 100),
  username citext not null unique check (username::text ~ '^[a-z0-9_]{3,32}$'),
  avatar text not null default '',
  cover text not null default '',
  bio text not null default '' check (char_length(bio) <= 500),
  role text not null default 'USER' check (role in ('USER','CREATOR','SELLER','MODERATOR','ADMIN')),
  status text not null default 'ACTIVE' check (status in ('ACTIVE','SUSPENDED','DELETED')),
  level integer not null default 1 check (level >= 1),
  xp bigint not null default 0 check (xp >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Anonymous meeting guests receive a short-lived Auth identity so they can
-- use the same private Realtime channel without becoming community members.
alter table public.profiles add column if not exists is_guest boolean not null default false;

create table if not exists public.wallets (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  available_balance numeric(20,8) not null default 0 check (available_balance >= 0),
  pending_balance numeric(20,8) not null default 0 check (pending_balance >= 0),
  total_earned numeric(20,8) not null default 0 check (total_earned >= 0),
  total_spent numeric(20,8) not null default 0 check (total_spent >= 0),
  currency text not null default 'USDT',
  updated_at timestamptz not null default now()
);

create table if not exists public.app_settings (
  key text primary key,
  value jsonb not null,
  is_secret boolean not null default false,
  updated_at timestamptz not null default now()
);

insert into public.app_settings(key, value, is_secret) values
  ('ice_servers', '[{"urls":"stun:stun.l.google.com:19302"}]'::jsonb, false)
on conflict (key) do nothing;

create table if not exists public.membership_plans (
  code text primary key check (code in ('MONTHLY','QUARTERLY','SEMESTER','ANNUAL','VIP_ANNUAL')),
  name text not null,
  duration_months integer not null check (duration_months in (1,3,6,12)),
  price_usd numeric(12,2) not null check (price_usd > 0),
  badge_tone text not null check (badge_tone in ('VIOLET','CYAN','AMBER','PLATINUM')),
  features jsonb not null default '[]'::jsonb,
  active boolean not null default true,
  sort_order integer not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Keep existing installations compatible with the new VIP plan.
alter table public.membership_plans drop constraint if exists membership_plans_code_check;
alter table public.membership_plans add constraint membership_plans_code_check
  check (code in ('MONTHLY','QUARTERLY','SEMESTER','ANNUAL','VIP_ANNUAL'));

insert into public.membership_plans(code,name,duration_months,price_usd,badge_tone,features,sort_order) values
  ('MONTHLY','Órbita mensual',1,80,'VIOLET','["Reuniones privadas","Sesiones LIVE","Chat y pantalla compartida"]'::jsonb,1),
  ('QUARTERLY','Nexo trimestral',3,250,'CYAN','["Reuniones privadas","Sesiones LIVE","Chat y pantalla compartida"]'::jsonb,2),
  ('SEMESTER','Horizonte semestral',6,499,'AMBER','["Reuniones privadas","Sesiones LIVE","Chat y pantalla compartida"]'::jsonb,3),
  ('ANNUAL','Constelación anual',12,999,'PLATINUM','["Reuniones privadas","Sesiones LIVE","Chat y pantalla compartida"]'::jsonb,4),
  ('VIP_ANNUAL','Membresía VIP anual · 2 accesos',12,1500,'PLATINUM','["Acceso anual para dos personas","Reuniones privadas","Sesiones LIVE","Chat y pantalla compartida"]'::jsonb,5)
on conflict (code) do update set name=excluded.name,duration_months=excluded.duration_months,
  price_usd=excluded.price_usd,badge_tone=excluded.badge_tone,features=excluded.features,
  active=excluded.active,sort_order=excluded.sort_order,updated_at=now();

-- Server-controlled allowlist. It is never readable or writable by clients.
create table if not exists public.admin_access_allowlist (
  email citext primary key,
  created_at timestamptz not null default now()
);

insert into public.admin_access_allowlist(email) values ('elkin56ty@gmail.com')
on conflict (email) do nothing;

create table if not exists public.membership_payment_orders (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  plan_code text not null references public.membership_plans(code) on delete restrict,
  network text not null check (network in ('TRC20','ERC20')),
  provider text not null default 'NOWPAYMENTS' check (provider='NOWPAYMENTS'),
  provider_payment_id text unique,
  price_usd numeric(12,2) not null check (price_usd > 0),
  pay_amount numeric(36,18),
  actually_paid numeric(36,18) not null default 0,
  pay_currency text,
  pay_address text,
  status text not null default 'CREATING' check (status in ('CREATING','WAITING','CONFIRMING','CONFIRMED','SENDING','FINISHED','PARTIALLY_PAID','FAILED','REFUNDED','EXPIRED')),
  expires_at timestamptz,
  confirmed_at timestamptz,
  provider_payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.memberships (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  plan_code text not null references public.membership_plans(code) on delete restrict,
  status text not null default 'ACTIVE' check (status in ('ACTIVE','CANCELED','EXPIRED')),
  starts_at timestamptz not null,
  expires_at timestamptz not null check (expires_at > starts_at),
  source_order_id uuid references public.membership_payment_orders(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Direct, on-chain USDT commerce. The browser can read only its own orders;
-- creation and confirmation are reserved for the crypto-payments Edge Function.
create table if not exists public.digital_products (
  code text primary key check (code ~ '^[A-Z0-9_]{3,64}$'),
  name text not null,
  description text not null default '',
  price_usd numeric(12,2) not null check (price_usd > 0),
  storage_bucket text not null,
  storage_path text not null,
  active boolean not null default true,
  sort_order integer not null default 100,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Independent catalog for Galaxy Store. These products are physical or
-- manually delivered items and do not alter the existing digital entitlements.
create table if not exists public.galaxy_store_products (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(title) between 2 and 120),
  description text not null check (char_length(description) between 1 and 1500),
  price_usdt numeric(12,2) not null check (price_usdt > 0 and price_usdt <= 1000000),
  image_path text not null check (image_path ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|jpeg|png|webp)$'),
  sold_out boolean not null default false,
  active boolean not null default true,
  created_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

insert into public.digital_products(code,name,description,price_usd,storage_bucket,storage_path,sort_order) values
  ('SCANNER_POWER_ELITE','Scanner Power Elite','Indicador privado para TradingView entregado como archivo Pine Script. Promoción recurrente renovada cada 24 horas.',650,'premium-downloads','SCANNER-POWER-ELITE.pine',1)
on conflict (code) do update set name=excluded.name,description=excluded.description,price_usd=excluded.price_usd,
  storage_bucket=excluded.storage_bucket,storage_path=excluded.storage_path,active=true,sort_order=excluded.sort_order,updated_at=now();

create table if not exists public.crypto_payment_orders (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  item_type text not null check (item_type in ('MEMBERSHIP','PRODUCT')),
  plan_code text references public.membership_plans(code) on delete restrict,
  product_code text references public.digital_products(code) on delete restrict,
  network text not null check (network in ('TRC20','ERC20')),
  destination_address text not null,
  price_usd numeric(12,2) not null check (price_usd > 0),
  expected_amount numeric(20,6) not null check (expected_amount > 0),
  tx_hash text,
  status text not null default 'AWAITING_PAYMENT' check (status in ('AWAITING_PAYMENT','VERIFYING','CONFIRMED','FAILED','EXPIRED')),
  confirmations integer not null default 0 check (confirmations >= 0),
  verified_amount numeric(20,6),
  chain_payload jsonb not null default '{}'::jsonb,
  expires_at timestamptz not null default (now() + interval '45 minutes'),
  confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((item_type='MEMBERSHIP' and plan_code is not null and product_code is null)
    or (item_type='PRODUCT' and product_code is not null and plan_code is null))
);

create unique index if not exists crypto_payment_tx_unique on public.crypto_payment_orders(network,lower(tx_hash)) where tx_hash is not null;
create unique index if not exists crypto_payment_open_amount_unique on public.crypto_payment_orders(network,destination_address,expected_amount)
  where status in ('AWAITING_PAYMENT','VERIFYING');
create index if not exists crypto_payment_user_created_idx on public.crypto_payment_orders(user_id,created_at desc);

create table if not exists public.product_entitlements (
  user_id uuid not null references public.profiles(id) on delete cascade,
  product_code text not null references public.digital_products(code) on delete restrict,
  source_order_id uuid not null references public.crypto_payment_orders(id) on delete restrict,
  granted_at timestamptz not null default now(),
  revoked_at timestamptz,
  primary key(user_id,product_code)
);

create table if not exists public.product_download_audit (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  product_code text not null references public.digital_products(code) on delete restrict,
  created_at timestamptz not null default now()
);

alter table public.memberships add column if not exists source_crypto_order_id uuid references public.crypto_payment_orders(id) on delete set null;

create table if not exists public.meeting_music_tracks (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(title) between 1 and 120),
  artist text not null default '' check (char_length(artist) <= 120),
  storage_path text not null unique,
  mime_type text not null,
  size_bytes bigint not null check (size_bytes between 1 and 104857600),
  active boolean not null default true,
  sort_order integer not null default 0,
  created_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.platform_reports (
  id uuid primary key default gen_random_uuid(), reporter_id uuid not null references public.profiles(id) on delete cascade,
  category text not null default 'PLATFORM' check (category in ('PLATFORM','MEETING','AUDIO','ACCOUNT','PAYMENT','OTHER')),
  subject text not null check (char_length(subject) between 4 and 140), details text not null check (char_length(details) between 10 and 3000),
  priority text not null default 'NORMAL' check (priority in ('LOW','NORMAL','HIGH','CRITICAL')),
  status text not null default 'OPEN' check (status in ('OPEN','IN_REVIEW','RESOLVED')),
  admin_notes text not null default '' check (char_length(admin_notes) <= 2000), resolved_at timestamptz,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);

create table if not exists public.direct_messages (
  id uuid primary key default gen_random_uuid(), sender_id uuid not null references public.profiles(id) on delete cascade,
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 2000), created_at timestamptz not null default now(),
  delivered_at timestamptz, read_at timestamptz,
  check (sender_id <> recipient_id)
);
create index if not exists platform_reports_reporter_created_idx on public.platform_reports(reporter_id,created_at desc);
create index if not exists platform_reports_status_priority_idx on public.platform_reports(status,priority,created_at desc);
create index if not exists direct_messages_pair_created_idx on public.direct_messages(sender_id,recipient_id,created_at desc);
create index if not exists direct_messages_recipient_unread_idx on public.direct_messages(recipient_id,created_at desc) where read_at is null;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('premium-downloads','premium-downloads',false,1048576,array['text/plain','application/octet-stream'])
on conflict(id) do update set public=false,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;

-- Public delivery is intentional for profile pictures, while Storage RLS below
-- restricts each authenticated account to its single deterministic object.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('profile-avatars','profile-avatars',true,5242880,array['image/jpeg','image/png','image/webp'])
on conflict(id) do update set public=true,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('galaxy-store-products','galaxy-store-products',true,8388608,array['image/jpeg','image/png','image/webp'])
on conflict(id) do update set public=true,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('meeting-music','meeting-music',true,104857600,array[
  'audio/mpeg','audio/mp3','audio/mp4','audio/x-m4a','audio/aac','audio/ogg','audio/webm',
  'audio/wav','audio/x-wav','audio/flac','audio/x-flac'
])
on conflict(id) do update set public=true,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;

create table if not exists public.meetings (
  id uuid primary key default gen_random_uuid(),
  host_id uuid not null references public.profiles(id) on delete restrict,
  room_code text not null unique check (room_code ~ '^[A-F0-9]{4}-[A-F0-9]{4}$'),
  password_hash text,
  title text not null check (char_length(title) between 1 and 140),
  waiting_room boolean not null default true,
  locked boolean not null default false,
  permissions jsonb not null default '{"screenShare":"ALL","chat":true,"reactions":true,"hostCanMute":true,"collaborationEnabled":true}'::jsonb,
  status text not null default 'ACTIVE' check (status in ('ACTIVE','ENDED')),
  starts_at timestamptz not null default now(),
  ended_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.meeting_participants (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.meetings(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null default 'PARTICIPANT' check (role in ('HOST','PARTICIPANT')),
  status text not null default 'WAITING' check (status in ('INVITED','WAITING','ADMITTED','DENIED')),
  joined_at timestamptz,
  left_at timestamptz,
  permissions jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(meeting_id, user_id)
);

create table if not exists public.meeting_invitations (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.meetings(id) on delete cascade,
  inviter_id uuid not null references public.profiles(id) on delete cascade,
  invitee_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'PENDING' check (status in ('PENDING','ACCEPTED','DECLINED')),
  created_at timestamptz not null default now(),
  responded_at timestamptz,
  unique(meeting_id, invitee_id)
);

alter table public.meeting_invitations add column if not exists seen_at timestamptz;
alter table public.meeting_invitations add column if not exists invite_count integer not null default 1 check (invite_count >= 1);

-- A share URL contains only a random, one-way token. It never exposes the room
-- password and is redeemed only after Supabase Auth has identified the guest.
create table if not exists public.meeting_share_links (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.meetings(id) on delete cascade,
  created_by uuid not null references public.profiles(id) on delete cascade,
  token_hash bytea not null unique,
  expires_at timestamptz not null default (now() + interval '7 days'),
  guest_limit integer not null default 1 check (guest_limit between 1 and 100),
  guest_count integer not null default 0 check (guest_count between 0 and guest_limit),
  revoked_at timestamptz,
  created_at timestamptz not null default now()
);

-- Session presence is informational only. Authentication remains valid until
-- the user explicitly signs out or Supabase revokes the refresh token.
create table if not exists public.user_session_state (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  active_session_id uuid,
  last_seen_at timestamptz,
  conflict_until timestamptz,
  updated_at timestamptz not null default now()
);

create table if not exists public.calendar_events (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid references public.meetings(id) on delete set null,
  created_by uuid not null references public.profiles(id) on delete restrict,
  title text not null check (char_length(title) between 1 and 140),
  description text not null default '' check (char_length(description) <= 800),
  kind text not null default 'MEETING' check (kind in ('MEETING','EVENT')),
  starts_at timestamptz not null,
  ends_at timestamptz not null check (ends_at > starts_at),
  series_id uuid,
  created_at timestamptz not null default now()
);

alter table public.meetings add column if not exists scheduled_ends_at timestamptz;
alter table public.meetings alter column permissions set default '{"screenShare":"ALL","chat":true,"reactions":true,"hostCanMute":true,"collaborationEnabled":true}'::jsonb;
update public.meetings
set permissions=jsonb_set(coalesce(permissions,'{}'::jsonb),'{collaborationEnabled}','true'::jsonb,true)
where not coalesce(permissions,'{}'::jsonb) ? 'collaborationEnabled';
-- Backfill legacy scheduled rooms so completed entries disappear from
-- "Mis reuniones" while their calendar record follows its normal retention.
update public.meetings meeting
set scheduled_ends_at=scheduled.ends_at,
  status=case when scheduled.ends_at<=now() then 'ENDED' else meeting.status end,
  ended_at=case when scheduled.ends_at<=now() then coalesce(meeting.ended_at,scheduled.ends_at) else meeting.ended_at end
from (
  select meeting_id,max(ends_at) ends_at
  from public.calendar_events
  where meeting_id is not null
  group by meeting_id
) scheduled
where meeting.id=scheduled.meeting_id and meeting.scheduled_ends_at is null;
-- The calendar table predates this consolidated schema and uses series_id for
-- weekly recurrences. CREATE TABLE IF NOT EXISTS does not add missing columns,
-- so keep the original column explicit for existing and fresh projects.
alter table public.calendar_events add column if not exists series_id uuid;
do $$ begin
  if exists(
    select 1 from information_schema.columns
    where table_schema='public' and table_name='calendar_events' and column_name='recurrence_group'
  ) then
    execute 'update public.calendar_events set series_id=coalesce(series_id,recurrence_group) where recurrence_group is not null';
  end if;
end $$;
create index if not exists calendar_events_range_idx on public.calendar_events(starts_at,ends_at);
create index if not exists meeting_share_links_meeting_idx on public.meeting_share_links(meeting_id,created_at desc);

create table if not exists public.meeting_messages (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.meetings(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete restrict,
  body text not null check (char_length(body) between 1 and 2000),
  reply_to_id uuid references public.meeting_messages(id) on delete set null,
  created_at timestamptz not null default now(),
  edited_at timestamptz,
  deleted_at timestamptz
);

create table if not exists public.meeting_message_reactions (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.meetings(id) on delete cascade,
  message_id uuid not null references public.meeting_messages(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  emoji text not null check (emoji in ('👍','👏','❤️','😂','🎉','🔥')),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(message_id, user_id, emoji)
);

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  actor_id uuid references public.profiles(id) on delete cascade,
  type text not null,
  title text not null,
  body text not null default '',
  resource_type text not null default '',
  resource_id uuid,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

alter table public.notifications add column if not exists actor_id uuid references public.profiles(id) on delete cascade;

create table if not exists public.meeting_commands (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.meetings(id) on delete cascade,
  issuer_id uuid not null references public.profiles(id) on delete cascade,
  target_user_id uuid not null references public.profiles(id) on delete cascade,
  command text not null check (command in ('MUTE')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '30 seconds'),
  consumed_at timestamptz
);

create index if not exists meetings_host_created_idx on public.meetings(host_id, created_at desc);
create index if not exists participants_user_status_idx on public.meeting_participants(user_id, status, meeting_id);
create index if not exists participants_meeting_status_idx on public.meeting_participants(meeting_id, status);
create index if not exists invitations_meeting_status_idx on public.meeting_invitations(meeting_id,status,created_at desc);
create index if not exists messages_meeting_created_idx on public.meeting_messages(meeting_id, created_at desc);
create index if not exists messages_sender_created_idx on public.meeting_messages(sender_id, created_at desc);
create index if not exists notifications_user_created_idx on public.notifications(user_id, created_at desc) where read_at is null;
create index if not exists notifications_user_type_idx on public.notifications(user_id, type, created_at desc);
create index if not exists meeting_commands_target_idx on public.meeting_commands(target_user_id, created_at desc) where consumed_at is null;
create index if not exists membership_orders_user_created_idx on public.membership_payment_orders(user_id, created_at desc);
create index if not exists membership_orders_provider_idx on public.membership_payment_orders(provider_payment_id) where provider_payment_id is not null;
create index if not exists memberships_expiry_idx on public.memberships(expires_at) where status='ACTIVE';

create or replace function public.touch_updated_at() returns trigger language plpgsql set search_path = public as $$
begin new.updated_at = now(); return new; end; $$;

drop trigger if exists profiles_touch_updated_at on public.profiles;
create trigger profiles_touch_updated_at before update on public.profiles for each row execute function public.touch_updated_at();
drop trigger if exists meetings_touch_updated_at on public.meetings;
create trigger meetings_touch_updated_at before update on public.meetings for each row execute function public.touch_updated_at();
drop trigger if exists participants_touch_updated_at on public.meeting_participants;
create trigger participants_touch_updated_at before update on public.meeting_participants for each row execute function public.touch_updated_at();
drop trigger if exists reactions_touch_updated_at on public.meeting_message_reactions;
create trigger reactions_touch_updated_at before update on public.meeting_message_reactions for each row execute function public.touch_updated_at();
drop trigger if exists membership_plans_touch_updated_at on public.membership_plans;
create trigger membership_plans_touch_updated_at before update on public.membership_plans for each row execute function public.touch_updated_at();
drop trigger if exists membership_orders_touch_updated_at on public.membership_payment_orders;
create trigger membership_orders_touch_updated_at before update on public.membership_payment_orders for each row execute function public.touch_updated_at();
drop trigger if exists memberships_touch_updated_at on public.memberships;
create trigger memberships_touch_updated_at before update on public.memberships for each row execute function public.touch_updated_at();
drop trigger if exists digital_products_touch_updated_at on public.digital_products;
create trigger digital_products_touch_updated_at before update on public.digital_products for each row execute function public.touch_updated_at();
drop trigger if exists galaxy_store_products_touch_updated_at on public.galaxy_store_products;
create trigger galaxy_store_products_touch_updated_at before update on public.galaxy_store_products for each row execute function public.touch_updated_at();
drop trigger if exists meeting_music_tracks_touch_updated_at on public.meeting_music_tracks;
create trigger meeting_music_tracks_touch_updated_at before update on public.meeting_music_tracks for each row execute function public.touch_updated_at();
drop trigger if exists platform_reports_touch_updated_at on public.platform_reports;
create trigger platform_reports_touch_updated_at before update on public.platform_reports for each row execute function public.touch_updated_at();
drop trigger if exists crypto_payment_orders_touch_updated_at on public.crypto_payment_orders;
create trigger crypto_payment_orders_touch_updated_at before update on public.crypto_payment_orders for each row execute function public.touch_updated_at();

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_name text;
  v_username text;
  v_username_base text;
  v_suffix text;
  v_role text := 'USER';
  v_is_guest boolean := coalesce(new.is_anonymous,false);
begin
  if v_is_guest and (
    coalesce(new.raw_user_meta_data->>'meeting_invite_token','') !~ '^[0-9a-f]{64}$'
    or not exists(
      select 1 from public.meeting_share_links link
      join public.meetings meeting on meeting.id=link.meeting_id
      where link.token_hash=extensions.digest(lower(new.raw_user_meta_data->>'meeting_invite_token'),'sha256')
        and link.revoked_at is null and link.expires_at>now() and link.guest_count<link.guest_limit
        and meeting.status='ACTIVE' and (meeting.scheduled_ends_at is null or meeting.scheduled_ends_at>now())
    )
  ) then
    raise exception 'Se requiere un enlace de reunion vigente para crear un invitado.';
  end if;
  v_suffix:=substr(replace(new.id::text,'-',''),1,10);
  v_name:=coalesce(nullif(trim(new.raw_user_meta_data->>'name'),''),nullif(trim(split_part(coalesce(new.email,''),'@',1)),''),'Usuario Galaxy');
  if char_length(v_name)<2 then v_name:='Usuario Galaxy'; end if;

  v_username_base:=lower(coalesce(nullif(trim(new.raw_user_meta_data->>'username'),''),split_part(coalesce(new.email,''),'@',1),''));
  v_username_base:=regexp_replace(v_username_base,'[^a-z0-9_]+','_','g');
  v_username_base:=trim(both '_' from v_username_base);
  if char_length(v_username_base)<3 then v_username_base:='galaxy_'||v_suffix; end if;
  v_username:=left(v_username_base,32);
  if exists(select 1 from public.admin_access_allowlist a where a.email=coalesce(new.email,'')) then
    v_role:='ADMIN';
  end if;
  begin
    insert into public.profiles(id,name,username,role,is_guest) values(new.id,left(v_name,100),v_username,v_role,v_is_guest);
  exception when unique_violation then
    v_username:=left(v_username_base,21)||'_'||v_suffix;
    insert into public.profiles(id,name,username,role,is_guest) values(new.id,left(v_name,100),v_username,v_role,v_is_guest);
  end;
  insert into public.wallets(user_id) values (new.id);
  return new;
end; $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.handle_new_user();

-- Applies the same protected administrator role to the existing account.
update public.profiles profile
set role='ADMIN'
from auth.users account
join public.admin_access_allowlist admin on admin.email=account.email
where profile.id=account.id and profile.role<>'ADMIN';

create or replace function public.require_user() returns uuid
language plpgsql stable security definer set search_path = public, auth as $$
declare v_user uuid := auth.uid();
begin if v_user is null then raise exception 'Inicia sesión para continuar.' using errcode = 'P0001'; end if; return v_user; end; $$;

create or replace function public.claim_user_session() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare
  v_user uuid:=auth.uid(); v_session uuid:=nullif(auth.jwt()->>'session_id','')::uuid;
  v_profile public.profiles;
begin
  if v_user is null or v_session is null then raise exception 'Inicia sesion para continuar.' using errcode='P0001'; end if;
  select * into v_profile from public.profiles where id=v_user;
  if v_profile.id is null then raise exception 'Tu perfil no esta disponible.' using errcode='P0001'; end if;
  insert into public.user_session_state(user_id,active_session_id,last_seen_at,conflict_until)
  values(v_user,v_session,now(),null)
  on conflict(user_id) do update set active_session_id=excluded.active_session_id,
    last_seen_at=excluded.last_seen_at,conflict_until=null,updated_at=now();
  return jsonb_build_object('status','ACTIVE','accountStatus',v_profile.status);
end; $$;

create or replace function public.heartbeat_user_session() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare
  v_user uuid:=auth.uid(); v_session uuid:=nullif(auth.jwt()->>'session_id','')::uuid;
  v_profile public.profiles;
begin
  if v_user is null or v_session is null then raise exception 'Inicia sesion para continuar.' using errcode='P0001'; end if;
  select * into v_profile from public.profiles where id=v_user;
  if v_profile.id is null then raise exception 'Tu perfil no esta disponible.' using errcode='P0001'; end if;
  insert into public.user_session_state(user_id,active_session_id,last_seen_at,conflict_until)
  values(v_user,v_session,now(),null)
  on conflict(user_id) do update set active_session_id=excluded.active_session_id,
    last_seen_at=excluded.last_seen_at,conflict_until=null,updated_at=now();
  return jsonb_build_object('status','ACTIVE','accountStatus',v_profile.status);
end; $$;

create or replace function public.release_user_session() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=auth.uid(); v_session uuid:=nullif(auth.jwt()->>'session_id','')::uuid;
begin
  update public.user_session_state set active_session_id=null,last_seen_at=null,updated_at=now()
  where user_id=v_user and active_session_id=v_session;
  return jsonb_build_object('released',found);
end; $$;

create or replace function public.require_user() returns uuid
language plpgsql stable security definer set search_path=public,auth as $$
declare
  v_user uuid:=auth.uid();
begin
  if v_user is null then raise exception 'Inicia sesion para continuar.' using errcode='P0001'; end if;
  if not exists(select 1 from public.profiles where id=v_user) then
    raise exception 'Tu perfil no esta disponible.' using errcode='P0001';
  end if;
  return v_user;
end; $$;

create or replace function public.require_admin() returns uuid
language plpgsql stable security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_user();
begin
  if not exists(select 1 from public.profiles where id=v_user and role='ADMIN' and status='ACTIVE') then
    raise exception 'Esta accion esta reservada al administrador.' using errcode='42501';
  end if;
  return v_user;
end; $$;

create or replace function public.is_current_session_valid() returns boolean
language sql stable security definer set search_path=public,auth as $$
  select exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='ACTIVE');
$$;

create or replace function public.is_meeting_music_controller() returns boolean
language sql stable security definer set search_path=public,auth as $$
  select exists(
    select 1 from auth.users account join public.profiles profile on profile.id=account.id
    where account.id=auth.uid() and lower(account.email)='elkin56ty@gmail.com' and profile.status='ACTIVE'
  );
$$;

create or replace function public.get_meeting_music_tracks() returns jsonb
language plpgsql stable security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_user(); v_result jsonb;
begin
  if not public.is_current_session_valid() then raise exception 'Tu perfil no esta activo.' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',track.id,'title',track.title,'artist',track.artist,'storagePath',track.storage_path,
    'mimeType',track.mime_type,'sizeBytes',track.size_bytes,'createdAt',track.created_at
  ) order by track.sort_order,track.created_at),'[]'::jsonb) into v_result
  from public.meeting_music_tracks track where track.active;
  return v_result;
end; $$;

create or replace function public.save_meeting_music_track(
  p_id uuid,p_title text,p_artist text,p_storage_path text,p_mime_type text,p_size_bytes bigint
) returns jsonb
language plpgsql security definer set search_path=public,auth,storage as $$
declare v_user uuid:=public.require_user(); v_track public.meeting_music_tracks;
begin
  if not public.is_meeting_music_controller() then raise exception 'Solo Elkin puede administrar la musica de las reuniones.' using errcode='42501'; end if;
  if char_length(trim(coalesce(p_title,''))) not between 1 and 120 or char_length(trim(coalesce(p_artist,'')))>120 then
    raise exception 'Los datos de la cancion no son validos.' using errcode='P0001';
  end if;
  if coalesce(p_storage_path,'') !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(mp3|m4a|aac|ogg|weba|wav|flac)$'
    or split_part(p_storage_path,'/',1)<>p_id::text then raise exception 'La ruta del audio no es valida.' using errcode='P0001'; end if;
  if p_mime_type not in ('audio/mpeg','audio/mp3','audio/mp4','audio/x-m4a','audio/aac','audio/ogg','audio/webm','audio/wav','audio/x-wav','audio/flac','audio/x-flac')
    or coalesce(p_size_bytes,0) not between 1 and 104857600 then raise exception 'El archivo de audio no es valido.' using errcode='P0001'; end if;
  if not exists(select 1 from storage.objects stored_object where stored_object.bucket_id='meeting-music' and stored_object.name=p_storage_path) then
    raise exception 'El archivo de audio no esta disponible.' using errcode='P0001';
  end if;
  insert into public.meeting_music_tracks(id,title,artist,storage_path,mime_type,size_bytes,sort_order,created_by)
  values(p_id,trim(p_title),trim(coalesce(p_artist,'')),p_storage_path,p_mime_type,p_size_bytes,
    coalesce((select max(sort_order)+1 from public.meeting_music_tracks),0),v_user)
  returning * into v_track;
  return jsonb_build_object('id',v_track.id,'title',v_track.title,'artist',v_track.artist,
    'storagePath',v_track.storage_path,'mimeType',v_track.mime_type,'sizeBytes',v_track.size_bytes,'createdAt',v_track.created_at);
end; $$;

create or replace function public.is_platform_reports_controller() returns boolean
language sql stable security definer set search_path=public,auth as $$
  select exists(select 1 from auth.users account join public.profiles profile on profile.id=account.id
    where account.id=auth.uid() and lower(account.email)='elkin56ty@gmail.com' and profile.status='ACTIVE');
$$;

create or replace function public.require_registered_member() returns uuid
language plpgsql stable security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_active_membership();
begin
  if exists(select 1 from public.profiles where id=v_user and is_guest) then raise exception 'Esta función requiere una cuenta registrada.' using errcode='P0001'; end if;
  return v_user;
end; $$;

create or replace function public.platform_report_view(p_report public.platform_reports) returns jsonb
language sql stable security definer set search_path=public as $$
  select jsonb_build_object('id',p_report.id,'reporterId',p_report.reporter_id,'reporterName',profile.name,
    'reporterUsername',profile.username,'reporterAvatar',profile.avatar,'reporterMembership',public.membership_view(profile.id),
    'category',p_report.category,'subject',p_report.subject,'details',p_report.details,'priority',p_report.priority,
    'status',p_report.status,'adminNotes',p_report.admin_notes,'resolvedAt',p_report.resolved_at,
    'createdAt',p_report.created_at,'updatedAt',p_report.updated_at)
  from public.profiles profile where profile.id=p_report.reporter_id;
$$;

create or replace function public.create_platform_report(p_category text,p_subject text,p_details text) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_report public.platform_reports;
begin
  if coalesce(p_category,'') not in ('PLATFORM','MEETING','AUDIO','ACCOUNT','PAYMENT','OTHER') then raise exception 'Selecciona una categoría válida.' using errcode='P0001'; end if;
  if char_length(trim(coalesce(p_subject,''))) not between 4 and 140 then raise exception 'El asunto debe tener entre 4 y 140 caracteres.' using errcode='P0001'; end if;
  if char_length(trim(coalesce(p_details,''))) not between 10 and 3000 then raise exception 'Los detalles deben tener entre 10 y 3000 caracteres.' using errcode='P0001'; end if;
  if (select count(*) from public.platform_reports where reporter_id=v_user and created_at>now()-interval '1 hour')>=10 then raise exception 'Alcanzaste el límite temporal de reportes. Intenta nuevamente más tarde.' using errcode='P0001'; end if;
  insert into public.platform_reports(reporter_id,category,subject,details) values(v_user,p_category,trim(p_subject),trim(p_details)) returning * into v_report;
  return public.platform_report_view(v_report);
end; $$;

create or replace function public.get_platform_reports() returns jsonb
language plpgsql stable security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_controller boolean:=public.is_platform_reports_controller(); v_result jsonb;
begin
  select coalesce(jsonb_agg(public.platform_report_view(report) order by
    case report.status when 'OPEN' then 0 when 'IN_REVIEW' then 1 else 2 end,
    case report.priority when 'CRITICAL' then 0 when 'HIGH' then 1 when 'NORMAL' then 2 else 3 end,report.created_at desc),'[]'::jsonb)
  into v_result from public.platform_reports report where v_controller or report.reporter_id=v_user;
  return v_result;
end; $$;

create or replace function public.update_platform_report(p_report_id uuid,p_priority text,p_status text,p_admin_notes text default '') returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_report public.platform_reports;
begin
  perform public.require_registered_member();
  if not public.is_platform_reports_controller() then raise exception 'Solo Elkin puede administrar los reportes.' using errcode='P0001'; end if;
  if coalesce(p_priority,'') not in ('LOW','NORMAL','HIGH','CRITICAL') or coalesce(p_status,'') not in ('OPEN','IN_REVIEW','RESOLVED') then raise exception 'La clasificación del reporte no es válida.' using errcode='P0001'; end if;
  if char_length(trim(coalesce(p_admin_notes,'')))>2000 then raise exception 'El seguimiento supera el límite permitido.' using errcode='P0001'; end if;
  update public.platform_reports set priority=p_priority,status=p_status,admin_notes=trim(coalesce(p_admin_notes,'')),resolved_at=case when p_status='RESOLVED' then coalesce(resolved_at,now()) else null end where id=p_report_id returning * into v_report;
  if v_report.id is null then raise exception 'El reporte ya no está disponible.' using errcode='P0001'; end if;
  return public.platform_report_view(v_report);
end; $$;

create or replace function public.delete_platform_report(p_report_id uuid) returns boolean
language plpgsql security definer set search_path=public,auth as $$
begin perform public.require_registered_member(); if not public.is_platform_reports_controller() then raise exception 'Solo Elkin puede eliminar reportes.' using errcode='P0001'; end if; delete from public.platform_reports where id=p_report_id; return found; end; $$;

create or replace function public.clear_platform_reports() returns integer
language plpgsql security definer set search_path=public,auth as $$
declare v_count integer;
begin perform public.require_registered_member(); if not public.is_platform_reports_controller() then raise exception 'Solo Elkin puede vaciar los reportes.' using errcode='P0001'; end if; delete from public.platform_reports; get diagnostics v_count=row_count; return v_count; end; $$;

create or replace function public.direct_messages_controller_id() returns uuid
language sql stable security definer set search_path=public,auth as $$
  select account.id from auth.users account join public.profiles profile on profile.id=account.id
  where lower(account.email)='elkin56ty@gmail.com' and profile.status='ACTIVE' and not profile.is_guest limit 1;
$$;

create or replace function public.can_direct_message(p_user_id uuid,p_peer_id uuid) returns boolean
language sql stable security definer set search_path=public,auth as $$
  select coalesce(p_user_id is not null and p_peer_id is not null and p_user_id<>p_peer_id
    and public.direct_messages_controller_id() in (p_user_id,p_peer_id)
    and exists(select 1 from public.profiles profile where profile.id=p_user_id and profile.status='ACTIVE' and not profile.is_guest and public.has_active_membership(profile.id))
    and exists(select 1 from public.profiles profile where profile.id=p_peer_id and profile.status='ACTIVE' and not profile.is_guest and public.has_active_membership(profile.id)),false);
$$;

create or replace function public.can_access_direct_message_topic(p_topic text) returns boolean
language plpgsql stable security definer set search_path=public,auth as $$
declare v_user uuid:=auth.uid(); v_left_text text:=split_part(coalesce(p_topic,''),':',2); v_right_text text:=split_part(coalesce(p_topic,''),':',3); v_left uuid; v_right uuid;
begin
  if coalesce(p_topic,'') !~ '^direct:[0-9a-f-]{36}:[0-9a-f-]{36}$' or split_part(p_topic,':',4)<>'' then return false; end if;
  begin v_left:=v_left_text::uuid; v_right:=v_right_text::uuid; exception when invalid_text_representation then return false; end;
  return v_user in (v_left,v_right) and v_left_text<v_right_text and public.can_direct_message(v_left,v_right);
end; $$;

create or replace function public.direct_message_view(p_message public.direct_messages) returns jsonb
language sql immutable set search_path=public as $$
  select jsonb_build_object('id',p_message.id,'senderId',p_message.sender_id,'recipientId',p_message.recipient_id,
    'body',p_message.body,'createdAt',p_message.created_at,'deliveredAt',p_message.delivered_at,'readAt',p_message.read_at);
$$;

create or replace function public.cleanup_expired_direct_messages() returns integer
language plpgsql security definer set search_path=public as $$
declare v_count integer;
begin
  delete from public.direct_messages where created_at<=now()-interval '24 hours';
  get diagnostics v_count=row_count;
  return v_count;
end; $$;

create or replace function public.get_direct_message_contacts() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_controller uuid:=public.direct_messages_controller_id(); v_result jsonb;
begin
  perform public.cleanup_expired_direct_messages();
  if v_controller is null then raise exception 'La cuenta de mensajería no está disponible.' using errcode='P0001'; end if;
  update public.direct_messages set delivered_at=coalesce(delivered_at,now()) where recipient_id=v_user and delivered_at is null;
  select coalesce(jsonb_agg(jsonb_build_object('id',contact.id,'name',contact.name,'username',contact.username,'avatar',contact.avatar,
    'membership',public.membership_view(contact.id),'lastMessage',case when latest.id is null then null else public.direct_message_view(latest) end,
    'unreadCount',(select count(*) from public.direct_messages unread where unread.sender_id=contact.id and unread.recipient_id=v_user and unread.read_at is null))
    order by latest.created_at desc nulls last,contact.name),'[]'::jsonb) into v_result
  from public.profiles contact left join lateral (select message.* from public.direct_messages message
    where ((message.sender_id=v_user and message.recipient_id=contact.id) or (message.sender_id=contact.id and message.recipient_id=v_user))
      and message.created_at>now()-interval '24 hours'
    order by message.created_at desc limit 1) latest on true
  where contact.id<>v_user and contact.status='ACTIVE' and not contact.is_guest and public.has_active_membership(contact.id)
    and (v_user=v_controller or contact.id=v_controller);
  return v_result;
end; $$;

create or replace function public.get_direct_messages(p_user_id uuid,p_limit integer default 200) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_result jsonb;
begin
  perform public.cleanup_expired_direct_messages();
  if not public.can_direct_message(v_user,p_user_id) then raise exception 'La conversación no está disponible.' using errcode='P0001'; end if;
  update public.direct_messages set delivered_at=coalesce(delivered_at,now()),read_at=coalesce(read_at,now())
  where sender_id=p_user_id and recipient_id=v_user and read_at is null and created_at>now()-interval '24 hours';
  select coalesce(jsonb_agg(public.direct_message_view(message) order by message.created_at),'[]'::jsonb) into v_result from (
    select * from public.direct_messages where ((sender_id=v_user and recipient_id=p_user_id) or (sender_id=p_user_id and recipient_id=v_user))
      and created_at>now()-interval '24 hours'
    order by created_at desc limit least(greatest(coalesce(p_limit,200),1),500)) message;
  return v_result;
end; $$;

create or replace function public.send_direct_message(p_recipient_id uuid,p_body text) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_message public.direct_messages;
begin
  if not public.can_direct_message(v_user,p_recipient_id) then raise exception 'No puedes enviar mensajes a esta cuenta.' using errcode='P0001'; end if;
  if char_length(trim(coalesce(p_body,''))) not between 1 and 2000 then raise exception 'El mensaje debe tener entre 1 y 2000 caracteres.' using errcode='P0001'; end if;
  if (select count(*) from public.direct_messages where sender_id=v_user and created_at>now()-interval '10 seconds')>=20 then raise exception 'Estás enviando mensajes demasiado rápido.' using errcode='P0001'; end if;
  insert into public.direct_messages(sender_id,recipient_id,body) values(v_user,p_recipient_id,trim(p_body)) returning * into v_message;
  return public.direct_message_view(v_message);
end; $$;

create or replace function public.mark_direct_messages_read(p_sender_id uuid) returns integer
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_count integer;
begin
  if not public.can_direct_message(v_user,p_sender_id) then raise exception 'La conversación no está disponible.' using errcode='P0001'; end if;
  update public.direct_messages set delivered_at=coalesce(delivered_at,now()),read_at=coalesce(read_at,now()) where sender_id=p_sender_id and recipient_id=v_user and read_at is null;
  get diagnostics v_count=row_count; return v_count;
end; $$;

create or replace function public.mark_direct_messages_delivered() returns integer
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_count integer;
begin update public.direct_messages set delivered_at=now() where recipient_id=v_user and delivered_at is null; get diagnostics v_count=row_count; return v_count; end; $$;

do $$
declare v_job record;
begin
  if exists(select 1 from pg_extension where extname='pg_cron') then
    for v_job in execute 'select jobid from cron.job where jobname=''galaxy-direct-messages-retention''' loop
      execute format('select cron.unschedule(%s)',v_job.jobid);
    end loop;
    execute 'select cron.schedule(''galaxy-direct-messages-retention'',''*/15 * * * *'',''select public.cleanup_expired_direct_messages();'')';
  end if;
exception when others then
  raise notice 'pg_cron no está disponible; la limpieza se ejecutará al abrir Mensajes.';
end $$;

create or replace function public.get_galaxy_store() returns jsonb
language plpgsql stable security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_user(); v_products jsonb;
begin
  if not exists(select 1 from public.profiles where id=v_user and status='ACTIVE') then
    raise exception 'Tu cuenta debe estar activa para acceder a Galaxy Store.' using errcode='P0001';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',product.id,'title',product.title,'description',product.description,
    'priceUsdt',product.price_usdt,'imagePath',product.image_path,'soldOut',product.sold_out,
    'createdAt',product.created_at,'updatedAt',product.updated_at
  ) order by product.created_at desc),'[]'::jsonb)
  into v_products from public.galaxy_store_products product where product.active;
  return v_products;
end; $$;

create or replace function public.save_galaxy_store_product(
  p_id uuid,p_title text,p_description text,p_price_usdt numeric,p_image_path text,p_sold_out boolean
) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_admin uuid:=public.require_admin(); v_product public.galaxy_store_products;
begin
  p_title:=trim(coalesce(p_title,''));
  p_description:=trim(coalesce(p_description,''));
  p_image_path:=trim(coalesce(p_image_path,''));
  if p_id is null then raise exception 'No fue posible identificar el producto.' using errcode='P0001'; end if;
  if char_length(p_title) not between 2 and 120 then raise exception 'El titulo debe tener entre 2 y 120 caracteres.' using errcode='P0001'; end if;
  if char_length(p_description) not between 1 and 1500 then raise exception 'La descripcion es obligatoria y no puede superar 1500 caracteres.' using errcode='P0001'; end if;
  if coalesce(p_price_usdt,0)<=0 or p_price_usdt>1000000 then raise exception 'Ingresa un precio valido en USDT.' using errcode='P0001'; end if;
  if p_image_path !~ ('^'||p_id::text||'/[0-9a-f-]{36}\.(jpg|jpeg|png|webp)$') then
    raise exception 'La ruta de imagen del producto no es valida.' using errcode='P0001';
  end if;
  if not exists(select 1 from storage.objects where bucket_id='galaxy-store-products' and name=p_image_path) then
    raise exception 'Primero debes subir una imagen valida para el producto.' using errcode='P0001';
  end if;
  insert into public.galaxy_store_products(id,title,description,price_usdt,image_path,sold_out,created_by)
  values(p_id,p_title,p_description,p_price_usdt,p_image_path,coalesce(p_sold_out,false),v_admin)
  on conflict(id) do update set title=excluded.title,description=excluded.description,
    price_usdt=excluded.price_usdt,image_path=excluded.image_path,sold_out=excluded.sold_out
  returning * into v_product;
  return jsonb_build_object(
    'id',v_product.id,'title',v_product.title,'description',v_product.description,
    'priceUsdt',v_product.price_usdt,'imagePath',v_product.image_path,'soldOut',v_product.sold_out,
    'createdAt',v_product.created_at,'updatedAt',v_product.updated_at
  );
end; $$;

-- Server-only bridge between encrypted Supabase Vault values and the TURN Edge
-- Function. Execution is granted exclusively to service_role at the end.
create or replace function public.get_turn_provider_config() returns jsonb
language sql stable security definer set search_path=public,vault as $$
  select jsonb_build_object(
    'keyId',max(decrypted_secret) filter(where name='cloudflare_turn_key_id'),
    'apiToken',max(decrypted_secret) filter(where name='cloudflare_turn_api_token'),
    'ttlSeconds',coalesce(
      nullif(max(decrypted_secret) filter(where name='turn_credential_ttl_seconds'),'')::integer,
      43200
    )
  )
  from vault.decrypted_secrets
  where name in ('cloudflare_turn_key_id','cloudflare_turn_api_token','turn_credential_ttl_seconds');
$$;

create or replace function public.membership_view(p_user_id uuid) returns jsonb
language sql stable security definer set search_path=public as $$
  select case when account.role='ADMIN' and account.status='ACTIVE' then jsonb_build_object(
    'isActive',true,'isLifetime',true,'status','ADMIN','planCode','ADMIN',
    'planName','Acceso administrativo','badgeTone','PLATINUM','remainingSeconds',null
  ) when m.user_id is null then jsonb_build_object('isActive',false) else jsonb_build_object(
    'isActive',m.status='ACTIVE' and m.expires_at>now(),'status',case when m.status='ACTIVE' and m.expires_at<=now() then 'EXPIRED' else m.status end,
    'planCode',m.plan_code,'planName',p.name,'badgeTone',p.badge_tone,'startsAt',m.starts_at,
    'expiresAt',m.expires_at,'remainingSeconds',greatest(0,floor(extract(epoch from m.expires_at-now())))::bigint
  ) end
  from (select p_user_id user_id) requested
  left join public.profiles account on account.id=requested.user_id
  left join public.memberships m on m.user_id=requested.user_id
  left join public.membership_plans p on p.code=m.plan_code;
$$;

create or replace function public.has_active_membership(p_user_id uuid default auth.uid()) returns boolean
language sql stable security definer set search_path=public,auth as $$
  -- Temporary community-open mode: every registered, active account can use
  -- meetings and LIVE. The legacy function name is retained for RPC compatibility.
  select exists(select 1 from public.profiles where id=p_user_id and status='ACTIVE');
$$;

create or replace function public.require_active_membership() returns uuid
language plpgsql stable security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_user();
begin
  if not public.has_active_membership(v_user) then
    raise exception 'Tu cuenta debe estar activa para acceder a reuniones y sesiones LIVE.' using errcode='P0001';
  end if;
  return v_user;
end; $$;

create or replace function public.get_membership_center() returns jsonb
language sql stable security definer set search_path=public,auth as $$
  with me as (select public.require_user() id)
  select jsonb_build_object(
    'membership',public.membership_view(me.id),
    'plans',coalesce((select jsonb_agg(jsonb_build_object(
      'code',p.code,'name',p.name,'durationMonths',p.duration_months,'priceUsd',p.price_usd,
      'badgeTone',p.badge_tone,'features',p.features
    ) order by p.sort_order) from public.membership_plans p where p.active),'[]'::jsonb),
    'orders',coalesce((select jsonb_agg(jsonb_build_object(
      'id',o.id,'planCode',o.plan_code,'network',o.network,'providerPaymentId',o.provider_payment_id,
      'priceUsd',o.price_usd,'payAmount',o.pay_amount,'actuallyPaid',o.actually_paid,
      'payCurrency',o.pay_currency,'payAddress',o.pay_address,'status',o.status,
      'expiresAt',o.expires_at,'confirmedAt',o.confirmed_at,'createdAt',o.created_at
    ) order by o.created_at desc) from (select * from public.membership_payment_orders where user_id=me.id order by created_at desc limit 20) o),'[]'::jsonb)
  ) from me;
$$;

create or replace function public.activate_membership_from_payment(
  p_order_id uuid,p_provider_payment_id text,p_provider_status text,p_actually_paid numeric,p_payload jsonb default '{}'::jsonb
) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare
  v_order public.membership_payment_orders; v_plan public.membership_plans; v_existing public.memberships;
  v_status text:=upper(trim(coalesce(p_provider_status,''))); v_currency text; v_start timestamptz; v_expires timestamptz;
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'Operación reservada al procesador de pagos.' using errcode='42501'; end if;
  select * into v_order from public.membership_payment_orders where id=p_order_id for update;
  if v_order.id is null or v_order.provider_payment_id is distinct from p_provider_payment_id then raise exception 'La orden de pago no coincide.' using errcode='P0001'; end if;
  select * into v_plan from public.membership_plans where code=v_order.plan_code and active;
  if v_plan.code is null then raise exception 'El plan ya no está disponible.' using errcode='P0001'; end if;
  v_currency:=case when v_order.network='TRC20' then 'usdttrc20' else 'usdterc20' end;

  if v_status='FINISHED' then
    if lower(coalesce(p_payload->>'pay_currency',''))<>v_currency
      or coalesce(p_payload->>'order_id','')<>v_order.id::text
      or nullif(p_payload->>'parent_payment_id','') is not null
      or coalesce(p_actually_paid,0)<coalesce(v_order.pay_amount,0) then
      raise exception 'El activo, la red o el importe recibido no coincide con la orden.' using errcode='P0001';
    end if;
    if v_order.status='FINISHED' then return public.membership_view(v_order.user_id); end if;
    select * into v_existing from public.memberships where user_id=v_order.user_id for update;
    v_start:=case when v_existing.status='ACTIVE' and v_existing.expires_at>now() then v_existing.expires_at else now() end;
    v_expires:=v_start+make_interval(months=>v_plan.duration_months);
    insert into public.memberships(user_id,plan_code,status,starts_at,expires_at,source_order_id)
    values(v_order.user_id,v_plan.code,'ACTIVE',case when v_existing.user_id is null or v_existing.expires_at<=now() then now() else v_existing.starts_at end,v_expires,v_order.id)
    on conflict(user_id) do update set plan_code=excluded.plan_code,status='ACTIVE',
      starts_at=case when public.memberships.expires_at>now() then public.memberships.starts_at else now() end,
      expires_at=excluded.expires_at,source_order_id=excluded.source_order_id;
    update public.membership_payment_orders set status='FINISHED',actually_paid=coalesce(p_actually_paid,0),
      confirmed_at=coalesce(confirmed_at,now()),provider_payload=coalesce(p_payload,'{}'::jsonb) where id=v_order.id;
    update public.wallets set total_spent=total_spent+v_order.price_usd where user_id=v_order.user_id;
    insert into public.notifications(user_id,type,title,body,resource_type,resource_id)
    values(v_order.user_id,'MEMBERSHIP_ACTIVATED','Tu membresía está activa',v_plan.name||' · acceso hasta '||to_char(v_expires,'YYYY-MM-DD'),'Membership',v_order.id);
  else
    update public.membership_payment_orders set status=case when v_status in ('WAITING','CONFIRMING','CONFIRMED','SENDING','PARTIALLY_PAID','FAILED','REFUNDED','EXPIRED') then v_status else status end,
      actually_paid=greatest(actually_paid,coalesce(p_actually_paid,0)),provider_payload=coalesce(p_payload,'{}'::jsonb) where id=v_order.id;
  end if;
  return public.membership_view(v_order.user_id);
end; $$;

create or replace function public.get_crypto_store() returns jsonb
language sql stable security definer set search_path=public,auth as $$
  with me as (select public.require_user() id)
  select jsonb_build_object(
    'products',coalesce((select jsonb_agg(jsonb_build_object(
      'code',p.code,'name',p.name,'description',p.description,'priceUsd',p.price_usd,
      'owned',exists(select 1 from public.product_entitlements e where e.user_id=me.id and e.product_code=p.code and e.revoked_at is null)
    ) order by p.sort_order) from public.digital_products p
      where p.active and exists(select 1 from public.profiles viewer where viewer.id=me.id and viewer.status='ACTIVE')),'[]'::jsonb),
    'orders',coalesce((select jsonb_agg(jsonb_build_object(
      'id',o.id,'itemType',o.item_type,'itemCode',coalesce(o.plan_code,o.product_code),'network',o.network,
      'priceUsd',o.price_usd,'payAmount',o.expected_amount,'payCurrency','USDT','payAddress',o.destination_address,
      'txHash',o.tx_hash,'status',o.status,'confirmations',o.confirmations,'expiresAt',o.expires_at,
      'confirmedAt',o.confirmed_at,'createdAt',o.created_at
    ) order by o.created_at desc) from (select * from public.crypto_payment_orders where user_id=me.id order by created_at desc limit 30) o),'[]'::jsonb)
  ) from me;
$$;

create or replace function public.confirm_crypto_payment(
  p_order_id uuid,p_tx_hash text,p_confirmations integer,p_verified_amount numeric,p_payload jsonb default '{}'::jsonb
) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare
  v_order public.crypto_payment_orders; v_plan public.membership_plans; v_existing public.memberships;
  v_start timestamptz; v_expires timestamptz;
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'Operación reservada al verificador blockchain.' using errcode='42501'; end if;
  select * into v_order from public.crypto_payment_orders where id=p_order_id for update;
  if v_order.id is null then raise exception 'La orden no existe.' using errcode='P0001'; end if;
  if v_order.status='CONFIRMED' then
    return jsonb_build_object('orderId',v_order.id,'status','CONFIRMED','membership',public.membership_view(v_order.user_id),
      'productCode',v_order.product_code,'downloadReady',v_order.product_code is not null);
  end if;
  if v_order.expires_at<now() then
    update public.crypto_payment_orders set status='EXPIRED',chain_payload=coalesce(p_payload,'{}'::jsonb) where id=v_order.id;
    raise exception 'La orden expiró; crea una nueva antes de pagar.' using errcode='P0001';
  end if;
  if coalesce(p_verified_amount,0)<>v_order.expected_amount then raise exception 'El importe recibido no coincide exactamente con la orden.' using errcode='P0001'; end if;
  if nullif(trim(coalesce(p_tx_hash,'')),'') is null then raise exception 'Falta el hash de la transacción.' using errcode='P0001'; end if;

  update public.crypto_payment_orders set tx_hash=lower(trim(p_tx_hash)),status='CONFIRMED',confirmations=greatest(0,coalesce(p_confirmations,0)),
    verified_amount=p_verified_amount,confirmed_at=now(),chain_payload=coalesce(p_payload,'{}'::jsonb) where id=v_order.id;

  if v_order.item_type='MEMBERSHIP' then
    select * into v_plan from public.membership_plans where code=v_order.plan_code and active;
    if v_plan.code is null then raise exception 'El plan ya no está disponible.' using errcode='P0001'; end if;
    select * into v_existing from public.memberships where user_id=v_order.user_id for update;
    v_start:=case when v_existing.status='ACTIVE' and v_existing.expires_at>now() then v_existing.expires_at else now() end;
    v_expires:=v_start+make_interval(months=>v_plan.duration_months);
    insert into public.memberships(user_id,plan_code,status,starts_at,expires_at,source_crypto_order_id)
    values(v_order.user_id,v_plan.code,'ACTIVE',case when v_existing.user_id is null or v_existing.expires_at<=now() then now() else v_existing.starts_at end,v_expires,v_order.id)
    on conflict(user_id) do update set plan_code=excluded.plan_code,status='ACTIVE',
      starts_at=case when public.memberships.expires_at>now() then public.memberships.starts_at else now() end,
      expires_at=excluded.expires_at,source_crypto_order_id=excluded.source_crypto_order_id;
    insert into public.notifications(user_id,type,title,body,resource_type,resource_id)
    values(v_order.user_id,'MEMBERSHIP_ACTIVATED','Tu membresía está activa',v_plan.name||' · acceso hasta '||to_char(v_expires,'YYYY-MM-DD'),'CryptoPayment',v_order.id);
  else
    insert into public.product_entitlements(user_id,product_code,source_order_id)
    values(v_order.user_id,v_order.product_code,v_order.id)
    on conflict(user_id,product_code) do update set source_order_id=excluded.source_order_id,granted_at=now(),revoked_at=null;
    insert into public.notifications(user_id,type,title,body,resource_type,resource_id)
    values(v_order.user_id,'PRODUCT_ACTIVATED','Tu Scanner está listo','La descarga privada de Scanner Power Elite fue habilitada.','CryptoPayment',v_order.id);
  end if;
  update public.wallets set total_spent=total_spent+v_order.price_usd where user_id=v_order.user_id;
  return jsonb_build_object('orderId',v_order.id,'status','CONFIRMED','membership',public.membership_view(v_order.user_id),
    'productCode',v_order.product_code,'downloadReady',v_order.product_code is not null);
exception when unique_violation then
  raise exception 'Esta transacción ya fue utilizada en otra orden.' using errcode='P0001';
end; $$;

create or replace function public.is_admitted_to_meeting(p_meeting_id uuid) returns boolean
language sql stable security definer set search_path = public, auth as $$
  select public.has_active_membership(auth.uid()) and exists(select 1 from public.meeting_participants where meeting_id = p_meeting_id and user_id = auth.uid() and status = 'ADMITTED');
$$;

-- Mantiene la autorización de canales privados rápida y aislada de las políticas
-- RLS de negocio. La presencia comunitaria expone solo qué cuentas están conectadas.
create or replace function public.can_access_realtime_topic(p_topic text,p_extension text) returns boolean
language sql stable security definer set search_path=public,auth as $$
  select public.is_current_session_valid() and p_extension in ('broadcast','presence') and (
    p_topic='user:'||(select auth.uid())::text
    or (p_topic='community:online' and p_extension='presence' and public.has_active_membership((select auth.uid()))
      and not exists(select 1 from public.profiles where id=(select auth.uid()) and is_guest))
    or p_topic like 'db:notifications:'||(select auth.uid())::text||':%'
    or p_topic like 'db:wallet:'||(select auth.uid())::text||':%'
    or p_topic like 'db:direct-messages:'||(select auth.uid())::text||':%'
    or (p_extension='broadcast' and public.can_access_direct_message_topic(p_topic))
    or (public.has_active_membership((select auth.uid())) and exists(
      select 1 from public.meeting_participants p
      where p.user_id=(select auth.uid()) and (
        (p.status='ADMITTED' and p_topic='meeting:'||p.meeting_id::text)
        or (p.status<>'DENIED' and p_topic like 'db:participants:'||p.meeting_id::text||':%')
      )
    ))
  );
$$;

create or replace function public.meeting_summary(p_meeting public.meetings, p_user uuid) returns jsonb
language sql stable set search_path = public as $$
  select jsonb_build_object('id', p_meeting.id, 'meetingId', p_meeting.id, 'title', p_meeting.title,
    'roomCode', p_meeting.room_code, 'status', p_meeting.status, 'waitingRoom', p_meeting.waiting_room,
    'locked', p_meeting.locked, 'host', p_meeting.host_id = p_user, 'hostId', p_meeting.host_id,
    'participantMicsLocked',coalesce(p_meeting.permissions->>'participantMicsLocked','false')='true',
    'collaborationEnabled',coalesce(p_meeting.permissions->>'collaborationEnabled','true')='true',
    'startsAt', p_meeting.starts_at, 'endedAt', p_meeting.ended_at,
    'scheduledEndsAt',p_meeting.scheduled_ends_at);
$$;

create or replace function public.get_current_user() returns jsonb
language sql stable security definer set search_path = public, auth as $$
  select jsonb_build_object('id', p.id, 'name', p.name, 'username', p.username, 'email', u.email,
    'avatar',p.avatar,'bio', p.bio, 'role', p.role, 'level', p.level, 'xp', p.xp, 'status', p.status,
    'isGuest',p.is_guest,
    'createdAt', p.created_at, 'emailVerified', u.email_confirmed_at is not null,
    'membership',public.membership_view(p.id),
    'wallet',coalesce((select jsonb_build_object('availableBalance',w.available_balance,'pendingBalance',w.pending_balance,
      'totalEarned',w.total_earned,'totalSpent',w.total_spent,'currency',w.currency) from public.wallets w where w.user_id=p.id),
      jsonb_build_object('availableBalance',0,'pendingBalance',0,'totalEarned',0,'totalSpent',0,'currency','USDT')))
  from public.profiles p join auth.users u on u.id = p.id where p.id = public.require_user();
$$;

create or replace function public.get_admin_users() returns jsonb
language sql stable security definer set search_path=public,auth as $$
  with admin as (select public.require_admin() id)
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',p.id,'name',p.name,'username',p.username,'email',u.email,'avatar',p.avatar,'membership',public.membership_view(p.id),'role',p.role,'status',p.status,
    'createdAt',p.created_at,'lastSeenAt',s.last_seen_at,'sessionActive',s.active_session_id is not null and s.last_seen_at>now()-interval '75 seconds'
  ) order by case when p.role='ADMIN' then 0 else 1 end,p.created_at desc),'[]'::jsonb)
  from public.profiles p join auth.users u on u.id=p.id cross join admin
  left join public.user_session_state s on s.user_id=p.id
  where p.status<>'DELETED' and not p.is_guest;
$$;

create or replace function public.set_user_access(p_user_id uuid,p_active boolean) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_admin uuid:=public.require_admin(); v_profile public.profiles;
begin
  if p_user_id=v_admin then raise exception 'No puedes bloquear tu propia cuenta administrativa.' using errcode='P0001'; end if;
  select * into v_profile from public.profiles where id=p_user_id for update;
  if v_profile.id is null or v_profile.role='ADMIN' then raise exception 'No puedes modificar esa cuenta.' using errcode='P0001'; end if;
  update public.profiles set status=case when coalesce(p_active,false) then 'ACTIVE' else 'SUSPENDED' end
  where id=p_user_id returning * into v_profile;
  return jsonb_build_object('id',v_profile.id,'status',v_profile.status,'active',v_profile.status='ACTIVE');
end; $$;

create or replace function public.update_profile(p_name text,p_username text,p_bio text default '') returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_user(); v_name text:=trim(coalesce(p_name,'')); v_username text:=lower(trim(coalesce(p_username,''))); v_bio text:=trim(coalesce(p_bio,''));
begin
  if char_length(v_name) not between 2 and 100 then raise exception 'El nombre debe tener entre 2 y 100 caracteres.' using errcode='P0001'; end if;
  if v_username !~ '^[a-z0-9_]{3,32}$' then raise exception 'El usuario debe tener entre 3 y 32 caracteres: letras minúsculas, números o guion bajo.' using errcode='P0001'; end if;
  if char_length(v_bio)>500 then raise exception 'La biografía no puede superar los 500 caracteres.' using errcode='P0001'; end if;
  begin
    update public.profiles set name=v_name,username=v_username,bio=v_bio where id=v_user and status='ACTIVE';
  exception when unique_violation then
    raise exception 'Ese nombre de usuario ya está en uso.' using errcode='P0001';
  end;
  if not found then raise exception 'Tu perfil no está disponible para edición.' using errcode='P0001'; end if;
  return public.get_current_user();
end; $$;

create or replace function public.update_profile_avatar(p_avatar text) returns jsonb
language plpgsql security definer set search_path=public,auth,storage as $$
declare
  v_user uuid:=public.require_user(); v_avatar text:=trim(coalesce(p_avatar,'')); v_object_name text;
begin
  if v_avatar<>'' and v_avatar !~ ('^'||v_user::text||'/profile\?v=[0-9]{13}$') then
    raise exception 'La ruta de la foto de perfil no es valida.' using errcode='P0001';
  end if;
  v_object_name:=split_part(v_avatar,'?',1);
  if v_avatar<>'' and not exists(
    select 1 from storage.objects where bucket_id='profile-avatars' and name=v_object_name
  ) then
    raise exception 'Primero debes subir una imagen valida.' using errcode='P0001';
  end if;
  update public.profiles set avatar=v_avatar where id=v_user and status='ACTIVE';
  if not found then raise exception 'Tu perfil no esta disponible para edicion.' using errcode='P0001'; end if;
  return public.get_current_user();
end; $$;

create or replace function public.get_bootstrap_data(p_modules text[] default array['user']) returns jsonb
language sql stable security definer set search_path = public, auth as $$
  select jsonb_build_object('generatedAt', now(), 'user', public.get_current_user());
$$;

create or replace function public.get_my_notifications(p_limit integer default 30) returns jsonb
language sql stable security definer set search_path=public,auth as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',notice.id,'type',notice.type,'title',notice.title,'body',notice.body,
    'resourceId',notice.resource_id,'actorId',notice.actor_id,'readAt',notice.read_at,
    'createdAt',notice.created_at,'meetingId',notice.meeting_id,'meetingTitle',notice.meeting_title,
    'roomCode',notice.room_code,'meetingStatus',notice.meeting_status,
    'participantId',notice.participant_id,'invitationId',notice.invitation_id,
    'invitationStatus',notice.invitation_status
  ) order by notice.created_at desc),'[]'::jsonb)
  from (
    select n.*,m.id meeting_id,m.title meeting_title,m.room_code,m.status meeting_status,
      mp.id participant_id,mi.id invitation_id,mi.status invitation_status
    from public.notifications n
    left join public.meetings m on m.id=n.resource_id and n.resource_type='Meeting'
    left join public.meeting_participants mp on n.type='MEETING_JOIN_REQUEST'
      and mp.meeting_id=n.resource_id and mp.user_id=n.actor_id
    left join public.meeting_invitations mi on n.type='MEETING_INVITE'
      and mi.meeting_id=n.resource_id and mi.invitee_id=n.user_id
    where n.user_id=public.require_user()
    order by n.created_at desc
    limit greatest(1,least(coalesce(p_limit,30),100))
  ) notice;
$$;

create or replace function public.mark_notification_read(p_notification_id uuid) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_user();
begin
  update public.notifications set read_at=coalesce(read_at,now()) where id=p_notification_id and user_id=v_user;
  if not found then raise exception 'No encontramos esa notificación.' using errcode='P0001'; end if;
  return jsonb_build_object('id',p_notification_id,'read',true);
end; $$;

create or replace function public.mark_all_notifications_read() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_user(); v_count integer:=0;
begin
  update public.notifications set read_at=now() where user_id=v_user and read_at is null;
  get diagnostics v_count=row_count;
  return jsonb_build_object('updated',v_count);
end; $$;

create or replace function public.create_meeting(p_title text, p_password text default '', p_waiting_room boolean default true) returns jsonb
language plpgsql security definer set search_path = public, auth, extensions as $$
declare v_user uuid := public.require_admin(); v_meeting public.meetings; v_code text; v_ice jsonb;
begin
  if not exists(select 1 from auth.users where id=v_user and lower(email)='elkin56ty@gmail.com') then
    raise exception 'Solo la cuenta propietaria puede crear reuniones.' using errcode='42501';
  end if;
  if char_length(trim(p_title)) not between 1 and 140 then raise exception 'Ingresa un título válido.' using errcode = 'P0001'; end if;
  if coalesce(p_password, '') <> '' and char_length(p_password) < 6 then raise exception 'La contraseña debe tener al menos 6 caracteres.' using errcode = 'P0001'; end if;
  loop v_code := upper(substr(encode(gen_random_bytes(4), 'hex'), 1, 4) || '-' || substr(encode(gen_random_bytes(4), 'hex'), 1, 4)); exit when not exists(select 1 from public.meetings where room_code = v_code); end loop;
  insert into public.meetings(host_id, room_code, password_hash, title, waiting_room)
  values(v_user, v_code, case when coalesce(p_password, '') = '' then null else crypt(p_password, gen_salt('bf', 10)) end, trim(p_title), coalesce(p_waiting_room, true)) returning * into v_meeting;
  insert into public.meeting_participants(meeting_id, user_id, role, status, joined_at) values(v_meeting.id, v_user, 'HOST', 'ADMITTED', now());
  select value into v_ice from public.app_settings where key='ice_servers';
  return public.meeting_summary(v_meeting,v_user)||jsonb_build_object(
    'role','HOST','participantStatus','ADMITTED','iceServers',coalesce(v_ice,'[]'::jsonb),'messages','[]'::jsonb
  );
end; $$;

drop function if exists public.create_meeting_share_link(uuid);
create or replace function public.create_meeting_share_link(p_meeting_id uuid,p_guest_limit integer default 1) returns jsonb
language plpgsql security definer set search_path=public,auth,extensions as $$
declare v_admin uuid:=public.require_admin(); v_token text; v_meeting public.meetings;
begin
  if coalesce(p_guest_limit,0) not between 1 and 100 then
    raise exception 'La cantidad de invitados debe estar entre 1 y 100.' using errcode='P0001';
  end if;
  select * into v_meeting from public.meetings where id=p_meeting_id and host_id=v_admin and status='ACTIVE';
  if v_meeting.id is null then raise exception 'Solo puedes compartir una reunion activa que hayas creado.' using errcode='P0001'; end if;
  delete from public.meeting_share_links where expires_at<=now() or revoked_at is not null;
  v_token:=encode(gen_random_bytes(32),'hex');
  insert into public.meeting_share_links(meeting_id,created_by,token_hash,expires_at,guest_limit)
  values(v_meeting.id,v_admin,digest(v_token,'sha256'),least(now()+interval '7 days',coalesce(v_meeting.scheduled_ends_at,now()+interval '7 days')),p_guest_limit);
  return jsonb_build_object('token',v_token,'expiresAt',least(now()+interval '7 days',coalesce(v_meeting.scheduled_ends_at,now()+interval '7 days')),
    'guestLimit',p_guest_limit);
end; $$;

create or replace function public.inspect_meeting_share_link(p_token text) returns jsonb
language plpgsql stable security definer set search_path=public,extensions as $$
declare v_link public.meeting_share_links; v_meeting public.meetings;
begin
  if coalesce(p_token,'') !~ '^[0-9a-f]{64}$' then raise exception 'El enlace de invitacion no es valido.' using errcode='P0001'; end if;
  select l.* into v_link from public.meeting_share_links l
  where l.token_hash=digest(lower(p_token),'sha256') and l.revoked_at is null and l.expires_at>now();
  if v_link.id is null then raise exception 'El enlace de invitacion expiro o fue revocado.' using errcode='P0001'; end if;
  select * into v_meeting from public.meetings where id=v_link.meeting_id and status='ACTIVE';
  if v_meeting.id is null or (v_meeting.scheduled_ends_at is not null and v_meeting.scheduled_ends_at<=now()) then
    raise exception 'La reunion ya no esta disponible.' using errcode='P0001';
  end if;
  if v_link.guest_count>=v_link.guest_limit then raise exception 'Este enlace ya completo su cantidad de invitados.' using errcode='P0001'; end if;
  return jsonb_build_object('title',v_meeting.title,'expiresAt',v_link.expires_at,
    'guestLimit',v_link.guest_limit,'guestsRemaining',v_link.guest_limit-v_link.guest_count);
end; $$;

create or replace function public.redeem_meeting_share_link(p_token text) returns jsonb
language plpgsql security definer set search_path=public,auth,extensions as $$
declare v_user uuid:=public.require_user(); v_link public.meeting_share_links; v_meeting public.meetings; v_profile public.profiles; v_ice jsonb;
begin
  if coalesce(p_token,'') !~ '^[0-9a-f]{64}$' then raise exception 'El enlace de invitacion no es valido.' using errcode='P0001'; end if;
  select l.* into v_link from public.meeting_share_links l
  where l.token_hash=digest(lower(p_token),'sha256') and l.revoked_at is null and l.expires_at>now() for update;
  if v_link.id is null then raise exception 'El enlace de invitacion expiro o fue revocado.' using errcode='P0001'; end if;
  select * into v_meeting from public.meetings where id=v_link.meeting_id and status='ACTIVE';
  if v_meeting.id is null or (v_meeting.scheduled_ends_at is not null and v_meeting.scheduled_ends_at<=now()) then
    raise exception 'La reunion ya no esta disponible.' using errcode='P0001';
  end if;
  select * into v_profile from public.profiles where id=v_user and status='ACTIVE';
  if v_profile.id is null then raise exception 'Tu perfil no esta disponible.' using errcode='P0001'; end if;
  if v_profile.is_guest and char_length(trim(v_profile.name)) not between 2 and 60 then
    raise exception 'Escribe tu nombre antes de entrar.' using errcode='P0001';
  end if;
  if v_profile.is_guest and not exists(
    select 1 from public.meeting_participants where meeting_id=v_meeting.id and user_id=v_user
  ) then
    if v_link.guest_count>=v_link.guest_limit then
      raise exception 'Este enlace ya completo su cantidad de invitados.' using errcode='P0001';
    end if;
    update public.meeting_share_links set guest_count=guest_count+1 where id=v_link.id;
  end if;
  insert into public.meeting_participants(meeting_id,user_id,role,status,joined_at,left_at)
  values(v_meeting.id,v_user,'PARTICIPANT','ADMITTED',now(),null)
  on conflict(meeting_id,user_id) do update set status='ADMITTED',joined_at=coalesce(public.meeting_participants.joined_at,now()),left_at=null;
  select value into v_ice from public.app_settings where key='ice_servers';
  return public.meeting_summary(v_meeting,v_user)||jsonb_build_object(
    'role','PARTICIPANT','participantStatus','ADMITTED','iceServers',coalesce(v_ice,'[]'::jsonb),
    'messages',public.get_meeting_messages(v_meeting.id,100),'guest',v_profile.is_guest);
end; $$;

create or replace function public.cleanup_old_calendar_events() returns integer
language plpgsql security definer set search_path=public as $$
declare v_count integer:=0;
begin
  update public.meetings set status='ENDED',ended_at=coalesce(ended_at,scheduled_ends_at)
  where status='ACTIVE' and scheduled_ends_at is not null and scheduled_ends_at<=now();
  delete from public.calendar_events where ends_at<now()-interval '7 days';
  get diagnostics v_count=row_count;
  return v_count;
end; $$;

create or replace function public.get_calendar_events(p_from timestamptz,p_to timestamptz) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_active_membership(); v_events jsonb;
begin
  perform public.cleanup_old_calendar_events();
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',e.id,'title',e.title,'description',e.description,'kind',e.kind,
    'startsAt',e.starts_at,'endsAt',e.ends_at,'recurring',e.series_id is not null,
    'roomCode',m.room_code,'status',case when e.ends_at<=now() then 'FINISHED' else 'ACTIVE' end
  ) order by e.starts_at),'[]'::jsonb) into v_events
  from public.calendar_events e left join public.meetings m on m.id=e.meeting_id
  where e.starts_at<least(p_to,p_from+interval '62 days') and e.ends_at>p_from
    and e.ends_at>=now()-interval '7 days';
  return jsonb_build_object('events',v_events,'serverNow',now(),
    'canManage',exists(select 1 from public.profiles where id=v_user and role='ADMIN' and status='ACTIVE'),
    'canDelete',exists(select 1 from auth.users account where account.id=v_user and lower(account.email)='elkin56ty@gmail.com'));
end; $$;

-- Legacy deployments made series_id NOT NULL, blocking every non-repeating event.
alter table public.calendar_events alter column series_id drop not null;
alter table public.calendar_events alter column series_id drop default;

-- One signature only: old named calls remain compatible through trailing defaults.
drop function if exists public.create_calendar_event(text,text,text,timestamptz,timestamptz,text,date);
drop function if exists public.create_calendar_event(text,text,timestamptz,timestamptz,text,text,date);
drop function if exists public.create_calendar_event(text,text,timestamptz,timestamptz,text,text,date,date,text);
create or replace function public.create_calendar_event(
  p_title text,p_description text,p_starts_at timestamptz,p_ends_at timestamptz,p_kind text,
  p_recurrence text default 'NONE',p_repeat_until date default null,
  p_month date default null,p_timezone text default 'UTC'
) returns jsonb language plpgsql security definer set search_path=public,auth,extensions as $$
declare
  v_admin uuid:=public.require_admin(); v_start timestamptz; v_end timestamptz;
  v_group uuid:=case when p_recurrence<>'NONE' then gen_random_uuid() else null end;
  v_meeting_id uuid; v_code text; v_count integer:=0; v_date date; v_first date; v_last date;
  v_local timestamp; v_duration interval; v_monthly boolean;
begin
  if char_length(trim(coalesce(p_title,''))) not between 1 and 140 then raise exception 'Ingresa un titulo valido.' using errcode='P0001'; end if;
  if char_length(coalesce(p_description,''))>800 then raise exception 'La descripcion es demasiado larga.' using errcode='P0001'; end if;
  if p_kind is null or p_kind not in ('MEETING','EVENT') or p_recurrence is null or p_recurrence not in ('NONE','WEEKLY','MONTH_WEEKDAYS','MONTH_SATURDAYS') then
    raise exception 'La programacion no es valida.' using errcode='P0001';
  end if;
  if p_timezone is null or not exists(select 1 from pg_timezone_names where name=p_timezone) then raise exception 'Selecciona una zona horaria valida.' using errcode='P0001'; end if;
  if p_starts_at is null or p_ends_at is null or not isfinite(p_starts_at) or not isfinite(p_ends_at) or p_ends_at<=p_starts_at then raise exception 'La hora final debe ser posterior a la hora de inicio.' using errcode='P0001'; end if;
  v_monthly:=p_recurrence in ('MONTH_WEEKDAYS','MONTH_SATURDAYS');
  v_local:=p_starts_at at time zone p_timezone;
  v_duration:=p_ends_at-p_starts_at;
  v_first:=v_local::date; v_last:=v_first;
  if not v_monthly and p_starts_at<now()-interval '5 minutes' then raise exception 'La fecha de inicio ya paso. Selecciona una fecha proxima.' using errcode='P0001'; end if;
  if p_recurrence='WEEKLY' then
    if p_repeat_until is null or p_repeat_until<v_first or p_repeat_until>v_first+364 then
      raise exception 'La repeticion semanal debe terminar dentro de los proximos 12 meses.' using errcode='P0001';
    end if;
    v_last:=p_repeat_until;
  elsif v_monthly then
    if p_month is null or not isfinite(p_month) or p_month<date_trunc('month',now() at time zone p_timezone)::date or p_month>(now() at time zone p_timezone)::date+730 then
      raise exception 'Selecciona un mes actual o futuro dentro de los proximos 24 meses.' using errcode='P0001';
    end if;
    v_first:=date_trunc('month',p_month)::date;
    v_last:=(v_first+interval '1 month'-interval '1 day')::date;
  end if;
  v_date:=v_first;
  while v_date<=v_last loop
    v_start:=case when not v_monthly and v_date=v_first then p_starts_at else (v_date+v_local::time) at time zone p_timezone end;
    v_end:=v_start+v_duration;
    if not v_monthly or (v_start>=now() and (
      (p_recurrence='MONTH_WEEKDAYS' and extract(isodow from v_date) between 1 and 5)
      or (p_recurrence='MONTH_SATURDAYS' and extract(isodow from v_date)=6))) then
      v_meeting_id:=null;
      if p_kind='MEETING' then
        loop
          v_code:=upper(substr(encode(gen_random_bytes(4),'hex'),1,4)||'-'||substr(encode(gen_random_bytes(4),'hex'),1,4));
          exit when not exists(select 1 from public.meetings where room_code=v_code);
        end loop;
        insert into public.meetings(host_id,room_code,title,waiting_room,status,starts_at,scheduled_ends_at)
        values(v_admin,v_code,trim(p_title),false,'ACTIVE',v_start,v_end) returning id into v_meeting_id;
        insert into public.meeting_participants(meeting_id,user_id,role,status,joined_at)
        values(v_meeting_id,v_admin,'HOST','ADMITTED',null);
      end if;
      insert into public.calendar_events(meeting_id,created_by,title,description,kind,starts_at,ends_at,series_id)
      values(v_meeting_id,v_admin,trim(p_title),trim(coalesce(p_description,'')),p_kind,v_start,v_end,v_group);
      v_count:=v_count+1;
    end if;
    v_date:=v_date+case when p_recurrence='WEEKLY' then 7 else 1 end;
  end loop;
  if v_count=0 then raise exception 'No quedan sesiones futuras para ese mes y horario.' using errcode='P0001'; end if;
  return jsonb_build_object('created',v_count);
end; $$;

revoke all on function public.create_calendar_event(text,text,timestamptz,timestamptz,text,text,date,date,text) from public,anon;
grant execute on function public.create_calendar_event(text,text,timestamptz,timestamptz,text,text,date,date,text) to authenticated;
notify pgrst,'reload schema';

create or replace function public.delete_calendar_meeting(p_event_id uuid) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare
  v_user uuid:=public.require_active_membership();
  v_event public.calendar_events;
begin
  if not exists(
    select 1 from auth.users account
    where account.id=v_user and lower(account.email)='elkin56ty@gmail.com'
  ) then
    raise exception 'Solo la cuenta propietaria puede eliminar reuniones del calendario.' using errcode='42501';
  end if;
  select * into v_event from public.calendar_events where id=p_event_id for update;
  if v_event.id is null then raise exception 'No encontramos esa reunión en el calendario.' using errcode='P0001'; end if;
  if v_event.kind<>'MEETING' then raise exception 'Solo se pueden eliminar reuniones con esta opción.' using errcode='P0001'; end if;
  if v_event.meeting_id is not null then
    delete from public.notifications where resource_type='Meeting' and resource_id=v_event.meeting_id;
    delete from public.meetings where id=v_event.meeting_id;
  end if;
  delete from public.calendar_events where id=v_event.id;
  return jsonb_build_object('eventId',v_event.id,'deleted',true);
end; $$;

create or replace function public.message_view(p_message public.meeting_messages, p_viewer uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', p_message.id, 'meetingId', p_message.meeting_id, 'senderId', p_message.sender_id,
    'senderName', p.name, 'senderUsername', p.username, 'senderAvatar',p.avatar,'senderMembership',public.membership_view(p.id),
    'body', case when p_message.deleted_at is null then p_message.body else 'Mensaje eliminado' end,
    'replyToId', p_message.reply_to_id, 'createdAt', p_message.created_at,
    'reactions', coalesce((select jsonb_agg(x order by x->>'emoji') from (
      select jsonb_build_object('emoji', r.emoji, 'count', count(*), 'mine', bool_or(r.user_id = p_viewer)) x
      from public.meeting_message_reactions r where r.message_id = p_message.id and r.active group by r.emoji
    ) q), '[]'::jsonb)) from public.profiles p where p.id = p_message.sender_id;
$$;

create or replace function public.get_meeting_messages(p_meeting_id uuid, p_limit integer default 100) returns jsonb
language plpgsql stable security definer set search_path = public, auth as $$
declare v_user uuid := public.require_user(); v_result jsonb;
begin
  if not public.is_admitted_to_meeting(p_meeting_id) then return '[]'::jsonb; end if;
  select coalesce(jsonb_agg(public.message_view(m, v_user) order by m.created_at), '[]'::jsonb) into v_result
  from (select * from public.meeting_messages where meeting_id = p_meeting_id order by created_at desc limit greatest(1, least(coalesce(p_limit,100),100))) m;
  return v_result;
end; $$;

create or replace function public.get_meeting_message(p_meeting_id uuid,p_message_id uuid) returns jsonb
language plpgsql stable security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_user(); v_message public.meeting_messages;
begin
  if not public.is_admitted_to_meeting(p_meeting_id) then return null; end if;
  select * into v_message from public.meeting_messages where id=p_message_id and meeting_id=p_meeting_id;
  if v_message.id is null then return null; end if;
  return public.message_view(v_message,v_user);
end; $$;

create or replace function public.join_meeting(p_room_code text, p_password text default '') returns jsonb
language plpgsql security definer set search_path = public, auth, extensions as $$
declare v_user uuid := public.require_active_membership(); v_meeting public.meetings; v_member public.meeting_participants; v_status text; v_role text; v_ice jsonb;
begin
  select * into v_meeting from public.meetings where room_code = upper(trim(p_room_code));
  if v_meeting.scheduled_ends_at is not null and (v_meeting.starts_at>now() or v_meeting.scheduled_ends_at<=now()) then
    raise exception 'La reunion programada no esta disponible en este momento.' using errcode='P0001';
  end if;
  if v_meeting.id is null or v_meeting.status = 'ENDED' then raise exception 'La sala no existe o ya terminó.' using errcode = 'P0001'; end if;
  select * into v_member from public.meeting_participants where meeting_id = v_meeting.id and user_id = v_user;
  if exists(select 1 from public.profiles where id=v_user and is_guest) and v_member.id is null then
    raise exception 'Este invitado solo puede entrar mediante su enlace autorizado.' using errcode='42501';
  end if;
  if v_meeting.host_id <> v_user and v_meeting.locked then raise exception 'La sala está bloqueada por el anfitrión.' using errcode = 'P0001'; end if;
  if v_meeting.host_id <> v_user and v_member.id is null and v_meeting.password_hash is not null and crypt(coalesce(p_password,''), v_meeting.password_hash) <> v_meeting.password_hash then raise exception 'La contraseña de la sala no coincide.' using errcode = 'P0001'; end if;
  v_role := case when v_meeting.host_id = v_user then 'HOST' else 'PARTICIPANT' end;
  v_status := case when v_meeting.host_id = v_user then 'ADMITTED' when v_member.status = 'DENIED' then 'DENIED' when v_member.status = 'ADMITTED' then 'ADMITTED' when v_meeting.waiting_room then 'WAITING' else 'ADMITTED' end;
  if v_status = 'DENIED' then raise exception 'El anfitrión no autorizó tu ingreso.' using errcode = 'P0001'; end if;
  insert into public.meeting_participants(meeting_id,user_id,role,status,joined_at,left_at)
  values(v_meeting.id,v_user,v_role,v_status,case when v_status='ADMITTED' then now() end,null)
  on conflict(meeting_id,user_id) do update set status=excluded.status, joined_at=coalesce(public.meeting_participants.joined_at,excluded.joined_at), left_at=null
  returning * into v_member;
  if v_status='WAITING' and not exists(
    select 1 from public.notifications where user_id=v_meeting.host_id and actor_id=v_user
      and type='MEETING_JOIN_REQUEST' and resource_id=v_meeting.id and read_at is null
  ) then
    insert into public.notifications(user_id,actor_id,type,title,body,resource_type,resource_id)
    select v_meeting.host_id,v_user,'MEETING_JOIN_REQUEST',p.name||' solicita entrar',
      v_meeting.title||' · '||v_meeting.room_code,'Meeting',v_meeting.id
    from public.profiles p where p.id=v_user;
  end if;
  select value into v_ice from public.app_settings where key = 'ice_servers';
  return public.meeting_summary(v_meeting,v_user) || jsonb_build_object('role',v_role,'participantStatus',v_status,
    'iceServers',coalesce(v_ice,'[]'::jsonb),'messages',case when v_status='ADMITTED' then public.get_meeting_messages(v_meeting.id,100) else '[]'::jsonb end);
end; $$;

create or replace function public.get_my_meetings() returns jsonb
language plpgsql security definer set search_path = public, auth as $$
declare v_user uuid:=public.require_active_membership(); v_result jsonb;
begin
  perform public.cleanup_old_calendar_events();
  select coalesce(jsonb_agg(public.meeting_summary(visible.meeting,v_user) order by visible.activity_at desc),'[]'::jsonb)
  into v_result from (
    select m meeting,m.updated_at activity_at from public.meetings m
    left join public.meeting_participants p on p.meeting_id=m.id and p.user_id=v_user
    where (m.host_id=v_user or (p.user_id=v_user and p.status<>'DENIED'))
      and m.status='ENDED'
      and (m.scheduled_ends_at is null or coalesce(m.ended_at,m.scheduled_ends_at)>now()-interval '1 minute')
    order by m.updated_at desc limit 40
  ) visible;
  return v_result;
end;
$$;

create or replace function public.get_meeting_state(p_meeting_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public, auth as $$
declare v_user uuid:=public.require_active_membership(); v_meeting public.meetings; v_member public.meeting_participants; v_waiting jsonb:='[]'::jsonb;
begin
  select * into v_meeting from public.meetings where id=p_meeting_id; select * into v_member from public.meeting_participants where meeting_id=p_meeting_id and user_id=v_user and status<>'DENIED';
  if v_meeting.id is null or (v_meeting.host_id<>v_user and v_member.id is null) then raise exception 'No perteneces a esta reunión.' using errcode='P0001'; end if;
  if v_meeting.host_id=v_user then select coalesce(jsonb_agg(jsonb_build_object('id',mp.id,'userId',mp.user_id,'name',p.name,'username',p.username,'avatar',p.avatar,'membership',public.membership_view(p.id))),'[]'::jsonb) into v_waiting from public.meeting_participants mp join public.profiles p on p.id=mp.user_id where mp.meeting_id=p_meeting_id and mp.status='WAITING'; end if;
  return public.meeting_summary(v_meeting,v_user)||jsonb_build_object('role',case when v_meeting.host_id=v_user then 'HOST' else v_member.role end,'participantStatus',coalesce(v_member.status,'ADMITTED'),'waitingParticipants',v_waiting);
end; $$;

create or replace function public.update_admission(p_meeting_id uuid,p_participant_id uuid,p_status text) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_active_membership(); v_participant public.meeting_participants;
begin
  if p_status not in ('ADMITTED','DENIED') then raise exception 'Estado de admisión inválido.' using errcode='P0001'; end if;
  if not exists(select 1 from public.meetings where id=p_meeting_id and host_id=v_user and status='ACTIVE') then raise exception 'Solo el anfitrión puede realizar esta acción.' using errcode='P0001'; end if;
  if p_status='ADMITTED' and not exists(select 1 from public.meeting_participants where id=p_participant_id and meeting_id=p_meeting_id and public.has_active_membership(user_id)) then raise exception 'La cuenta de ese participante no está activa.' using errcode='P0001'; end if;
  update public.meeting_participants set status=p_status,joined_at=case when p_status='ADMITTED' then now() else joined_at end,left_at=case when p_status='DENIED' then now() else null end where id=p_participant_id and meeting_id=p_meeting_id returning * into v_participant;
  if v_participant.id is null then raise exception 'No encontramos a ese participante.' using errcode='P0001'; end if;
  update public.notifications set read_at=coalesce(read_at,now()) where user_id=v_user and actor_id=v_participant.user_id
    and type='MEETING_JOIN_REQUEST' and resource_id=p_meeting_id and read_at is null;
  insert into public.notifications(user_id,actor_id,type,title,body,resource_type,resource_id)
  values(v_participant.user_id,v_user,'MEETING_'||p_status,case when p_status='ADMITTED' then 'Ingreso autorizado' else 'Ingreso rechazado' end,'La solicitud de ingreso cambió de estado.','Meeting',p_meeting_id);
  return jsonb_build_object('participantId',v_participant.id,'status',p_status);
end; $$;

create or replace function public.admit_meeting_participant(p_meeting_id uuid,p_participant_id uuid) returns jsonb language sql security definer set search_path=public as $$ select public.update_admission(p_meeting_id,p_participant_id,'ADMITTED'); $$;
create or replace function public.deny_meeting_participant(p_meeting_id uuid,p_participant_id uuid) returns jsonb language sql security definer set search_path=public as $$ select public.update_admission(p_meeting_id,p_participant_id,'DENIED'); $$;

create or replace function public.set_meeting_locked(p_meeting_id uuid,p_locked boolean) returns jsonb language plpgsql security definer set search_path=public,auth as $$
begin if not exists(select 1 from public.meetings where id=p_meeting_id and host_id=public.require_active_membership()) then raise exception 'Solo el anfitrión puede realizar esta acción.' using errcode='P0001'; end if; update public.meetings set locked=coalesce(p_locked,false) where id=p_meeting_id; return jsonb_build_object('locked',coalesce(p_locked,false)); end; $$;

create or replace function public.set_participant_mics_locked(p_meeting_id uuid,p_locked boolean) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_host uuid:=public.require_active_membership(); v_locked boolean:=coalesce(p_locked,false);
begin
  update public.meetings set permissions=jsonb_set(coalesce(permissions,'{}'::jsonb),'{participantMicsLocked}',to_jsonb(v_locked),true)
  where id=p_meeting_id and host_id=v_host and status='ACTIVE';
  if not found then raise exception 'Solo el anfitrión puede controlar los micrófonos.' using errcode='P0001'; end if;
  return jsonb_build_object('meetingId',p_meeting_id,'participantMicsLocked',v_locked);
end; $$;

create or replace function public.set_meeting_collaboration_enabled(p_meeting_id uuid,p_enabled boolean) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_admin uuid:=public.require_admin(); v_enabled boolean:=coalesce(p_enabled,true);
begin
  update public.meetings
  set permissions=jsonb_set(coalesce(permissions,'{}'::jsonb),'{collaborationEnabled}',to_jsonb(v_enabled),true)
  where id=p_meeting_id and host_id=v_admin and status='ACTIVE';
  if not found then raise exception 'Solo el administrador anfitrión puede controlar la colaboración.' using errcode='P0001'; end if;
  return jsonb_build_object('meetingId',p_meeting_id,'collaborationEnabled',v_enabled);
end; $$;

create or replace function public.end_meeting(p_meeting_id uuid) returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare v_deleted_messages integer:=0;
begin
  if not exists(select 1 from public.meetings where id=p_meeting_id and host_id=public.require_active_membership()) then raise exception 'Solo el anfitrión puede realizar esta acción.' using errcode='P0001'; end if;
  update public.meetings set status='ENDED',ended_at=coalesce(ended_at,now()) where id=p_meeting_id;
  delete from public.meeting_messages where meeting_id=p_meeting_id;
  get diagnostics v_deleted_messages=row_count;
  return jsonb_build_object('meetingId',p_meeting_id,'status','ENDED','messagesDeleted',v_deleted_messages);
end; $$;

-- A restart is a new session in the same room and is reserved for the creator.
-- Previous guests, invitations, commands and meeting notifications are cleared
-- so records from the prior session never carry access into the new one.
create or replace function public.restart_meeting(p_meeting_id uuid) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_active_membership(); v_meeting public.meetings; v_ice jsonb;
begin
  select * into v_meeting from public.meetings where id=p_meeting_id for update;
  if v_meeting.id is null then raise exception 'No encontramos esa reunión.' using errcode='P0001'; end if;
  if v_meeting.host_id<>v_user then raise exception 'Solo quien creó la reunión puede reiniciarla.' using errcode='42501'; end if;
  if v_meeting.status<>'ENDED' then raise exception 'La reunión todavía está activa.' using errcode='P0001'; end if;

  delete from public.notifications where resource_type='Meeting' and resource_id=p_meeting_id;
  delete from public.meeting_invitations where meeting_id=p_meeting_id;
  delete from public.meeting_commands where meeting_id=p_meeting_id;
  delete from public.meeting_participants where meeting_id=p_meeting_id and user_id<>v_user;
  insert into public.meeting_participants(meeting_id,user_id,role,status,joined_at,left_at,permissions)
  values(p_meeting_id,v_user,'HOST','ADMITTED',now(),null,'{}'::jsonb)
  on conflict(meeting_id,user_id) do update set role='HOST',status='ADMITTED',joined_at=now(),left_at=null,permissions='{}'::jsonb;
  update public.meetings set status='ACTIVE',starts_at=now(),ended_at=null,locked=false,
    permissions=jsonb_set(jsonb_set(coalesce(permissions,'{}'::jsonb),'{participantMicsLocked}','false'::jsonb,true),'{collaborationEnabled}','true'::jsonb,true)
  where id=p_meeting_id returning * into v_meeting;
  select value into v_ice from public.app_settings where key='ice_servers';
  return public.meeting_summary(v_meeting,v_user)||jsonb_build_object(
    'role','HOST','participantStatus','ADMITTED','iceServers',coalesce(v_ice,'[]'::jsonb),'messages','[]'::jsonb
  );
end; $$;

-- The creator permanently deletes an ended room. Other participants only
-- remove it from their own history, without affecting the creator's record.
create or replace function public.remove_ended_meeting(p_meeting_id uuid) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_active_membership(); v_meeting public.meetings; v_scope text;
begin
  select * into v_meeting from public.meetings where id=p_meeting_id for update;
  if v_meeting.id is null then raise exception 'No encontramos esa reunión.' using errcode='P0001'; end if;
  if v_meeting.status<>'ENDED' then raise exception 'Solo puedes eliminar reuniones finalizadas.' using errcode='P0001'; end if;
  if v_meeting.host_id=v_user then
    delete from public.notifications where resource_type='Meeting' and resource_id=p_meeting_id;
    delete from public.meetings where id=p_meeting_id;
    v_scope:='GLOBAL';
  else
    if not exists(select 1 from public.meeting_participants where meeting_id=p_meeting_id and user_id=v_user) then
      raise exception 'Esa reunión no pertenece a tu historial.' using errcode='42501';
    end if;
    delete from public.notifications where user_id=v_user and resource_type='Meeting' and resource_id=p_meeting_id;
    delete from public.meeting_invitations where meeting_id=p_meeting_id and invitee_id=v_user;
    delete from public.meeting_participants where meeting_id=p_meeting_id and user_id=v_user;
    v_scope:='PERSONAL';
  end if;
  return jsonb_build_object('meetingId',p_meeting_id,'removed',true,'scope',v_scope);
end; $$;

-- Aplica la misma política de retención a reuniones finalizadas anteriormente.
-- Las reacciones asociadas se eliminan por su clave foránea ON DELETE CASCADE.
delete from public.meeting_messages msg
using public.meetings meeting
where msg.meeting_id=meeting.id and meeting.status='ENDED';

create or replace function public.get_community_members(p_query text default '') returns jsonb language sql stable security definer set search_path=public,auth as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'username',p.username,'avatar',p.avatar,'membership',public.membership_view(p.id)) order by p.name),'[]'::jsonb) from (select * from public.profiles where id<>public.require_active_membership() and status='ACTIVE' and not is_guest and public.has_active_membership(id) and (coalesce(trim(p_query),'')='' or name ilike '%'||trim(p_query)||'%' or username::text ilike '%'||trim(p_query)||'%') order by name limit 100) p;
$$;

create or replace function public.get_meeting_invite_candidates(p_meeting_id uuid,p_query text default '') returns jsonb
language plpgsql stable security definer set search_path=public,auth as $$
declare v_host uuid:=public.require_active_membership(); v_result jsonb;
begin
  if not exists(select 1 from public.meetings where id=p_meeting_id and host_id=v_host and status='ACTIVE') then
    raise exception 'Solo el anfitrión puede consultar las invitaciones.' using errcode='P0001';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',candidate.id,'name',candidate.name,'username',candidate.username,'avatar',candidate.avatar,'membership',public.membership_view(candidate.id),
    'invitationId',candidate.invitation_id,'invitationStatus',candidate.invitation_status,
    'invitationSeenAt',candidate.seen_at,'invitationRespondedAt',candidate.responded_at,
    'invitationCreatedAt',candidate.invitation_created_at,'inviteCount',candidate.invite_count,
    'participantStatus',candidate.participant_status
  ) order by candidate.name),'[]'::jsonb) into v_result
  from (
    select p.id,p.name,p.username,p.avatar,mi.id invitation_id,mi.status invitation_status,
      mi.seen_at,mi.responded_at,mi.created_at invitation_created_at,coalesce(mi.invite_count,0) invite_count,
      mp.status participant_status
    from public.profiles p
    left join public.meeting_invitations mi on mi.meeting_id=p_meeting_id and mi.invitee_id=p.id
    left join public.meeting_participants mp on mp.meeting_id=p_meeting_id and mp.user_id=p.id
    where p.id<>v_host and p.status='ACTIVE' and not p.is_guest and public.has_active_membership(p.id)
      and (coalesce(trim(p_query),'')='' or p.name ilike '%'||trim(p_query)||'%' or p.username::text ilike '%'||trim(p_query)||'%')
    order by p.name limit 100
  ) candidate;
  return v_result;
end; $$;

create or replace function public.mark_meeting_invitation_seen(p_invitation_id uuid) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_active_membership(); v_invite public.meeting_invitations;
begin
  update public.meeting_invitations set seen_at=coalesce(seen_at,now())
  where id=p_invitation_id and invitee_id=v_user and status='PENDING'
  returning * into v_invite;
  if v_invite.id is null then return jsonb_build_object('invitationId',p_invitation_id,'seen',false); end if;
  return jsonb_build_object('invitationId',v_invite.id,'seen',true,'seenAt',v_invite.seen_at);
end; $$;

create or replace function public.invite_to_meeting(p_meeting_id uuid,p_user_id uuid) returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare v_host uuid:=public.require_active_membership(); v_profile public.profiles; v_invite public.meeting_invitations;
begin
  if not exists(select 1 from public.meetings where id=p_meeting_id and host_id=v_host and status='ACTIVE') then raise exception 'Solo el anfitrión puede invitar.' using errcode='P0001'; end if;
  select * into v_profile from public.profiles where id=p_user_id and status='ACTIVE'; if v_profile.id is null or p_user_id=v_host then raise exception 'No encontramos a ese usuario activo.' using errcode='P0001'; end if;
  if not public.has_active_membership(p_user_id) then raise exception 'Ese usuario necesita una cuenta activa para recibir invitaciones.' using errcode='P0001'; end if;
  if exists(select 1 from public.meeting_participants where meeting_id=p_meeting_id and user_id=p_user_id and status='ADMITTED') then
    raise exception 'Ese usuario ya se encuentra dentro de la reunión.' using errcode='P0001';
  end if;
  select * into v_invite from public.meeting_invitations where meeting_id=p_meeting_id and invitee_id=p_user_id;
  if v_invite.id is not null and v_invite.status='PENDING' then
    return jsonb_build_object('id',v_invite.id,'userId',p_user_id,'name',v_profile.name,'status','PENDING',
      'seenAt',v_invite.seen_at,'inviteCount',v_invite.invite_count);
  end if;
  insert into public.meeting_invitations(meeting_id,inviter_id,invitee_id) values(p_meeting_id,v_host,p_user_id)
  on conflict(meeting_id,invitee_id) do update set inviter_id=excluded.inviter_id,status='PENDING',created_at=now(),
    responded_at=null,seen_at=null,invite_count=public.meeting_invitations.invite_count+1 returning * into v_invite;
  insert into public.meeting_participants(meeting_id,user_id,role,status) values(p_meeting_id,p_user_id,'PARTICIPANT','INVITED')
  on conflict(meeting_id,user_id) do update set status=case when public.meeting_participants.status='ADMITTED' then 'ADMITTED' else 'INVITED' end,left_at=null;
  update public.notifications set read_at=coalesce(read_at,now()) where user_id=p_user_id and type='MEETING_INVITE' and resource_id=p_meeting_id and read_at is null;
  insert into public.notifications(user_id,actor_id,type,title,body,resource_type,resource_id) select p_user_id,v_host,'MEETING_INVITE',p.name||' te invitó a una reunión',m.title||' · '||m.room_code,'Meeting',m.id from public.meetings m join public.profiles p on p.id=v_host where m.id=p_meeting_id;
  return jsonb_build_object('id',v_invite.id,'userId',p_user_id,'name',v_profile.name,'status','PENDING',
    'seenAt',v_invite.seen_at,'inviteCount',v_invite.invite_count);
end; $$;

create or replace function public.respond_to_meeting_invitation(p_invitation_id uuid,p_status text) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_active_membership(); v_invite public.meeting_invitations; v_meeting public.meetings;
begin
  if p_status not in ('ACCEPTED','DECLINED') then raise exception 'Respuesta de invitación inválida.' using errcode='P0001'; end if;
  select * into v_invite from public.meeting_invitations where id=p_invitation_id and invitee_id=v_user for update;
  if v_invite.id is null then raise exception 'No encontramos esa invitación.' using errcode='P0001'; end if;
  select * into v_meeting from public.meetings where id=v_invite.meeting_id;
  if v_meeting.id is null or v_meeting.status<>'ACTIVE' then raise exception 'La reunión ya no está disponible.' using errcode='P0001'; end if;
  if v_invite.status<>'PENDING' then
    if v_invite.status=p_status then
      return jsonb_build_object('invitationId',v_invite.id,'status',v_invite.status,'meetingId',v_meeting.id,
        'title',v_meeting.title,'roomCode',v_meeting.room_code);
    end if;
    raise exception 'Esta invitación ya fue respondida.' using errcode='P0001';
  end if;
  update public.meeting_invitations set status=p_status,responded_at=now() where id=v_invite.id;
  update public.meeting_participants set status=case when p_status='ACCEPTED' then 'ADMITTED' else 'DENIED' end,
    left_at=case when p_status='DECLINED' then now() else null end
  where meeting_id=v_invite.meeting_id and user_id=v_user;
  update public.notifications set read_at=coalesce(read_at,now()) where user_id=v_user and type='MEETING_INVITE'
    and resource_id=v_invite.meeting_id and read_at is null;
  update public.notifications set read_at=coalesce(read_at,now()) where user_id=v_invite.inviter_id and actor_id=v_user
    and type='MEETING_JOIN_REQUEST' and resource_id=v_invite.meeting_id and read_at is null;
  insert into public.notifications(user_id,actor_id,type,title,body,resource_type,resource_id)
  select v_invite.inviter_id,v_user,'MEETING_INVITE_'||p_status,
    p.name||case when p_status='ACCEPTED' then ' aceptó tu invitación' else ' rechazó tu invitación' end,
    v_meeting.title||' · '||v_meeting.room_code,'Meeting',v_meeting.id
  from public.profiles p where p.id=v_user;
  return jsonb_build_object('invitationId',v_invite.id,'status',p_status,'meetingId',v_meeting.id,
    'title',v_meeting.title,'roomCode',v_meeting.room_code);
end; $$;

create or replace function public.post_meeting_message(p_meeting_id uuid,p_body text,p_reply_to_id uuid default null) returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_active_membership(); v_message public.meeting_messages;
begin
  if not public.is_admitted_to_meeting(p_meeting_id) then raise exception 'Aún no has sido admitido.' using errcode='P0001'; end if;
  perform 1 from public.meetings where id=p_meeting_id and status='ACTIVE' for update;
  if not found then raise exception 'La reunión ya terminó.' using errcode='P0001'; end if;
  if char_length(trim(coalesce(p_body,''))) not between 1 and 2000 then raise exception 'Escribe un mensaje válido.' using errcode='P0001'; end if;
  if p_reply_to_id is not null and not exists(select 1 from public.meeting_messages where id=p_reply_to_id and meeting_id=p_meeting_id) then raise exception 'El mensaje respondido no pertenece a esta reunión.' using errcode='P0001'; end if;
  if (select count(*)>=20 from public.meeting_messages where sender_id=v_user and created_at>now()-interval '10 seconds') then raise exception 'Has enviado demasiados mensajes. Espera unos segundos.' using errcode='P0001'; end if;
  insert into public.meeting_messages(meeting_id,sender_id,body,reply_to_id) values(p_meeting_id,v_user,trim(p_body),p_reply_to_id) returning * into v_message; return public.message_view(v_message,v_user);
end; $$;

create or replace function public.react_to_meeting_message(p_meeting_id uuid,p_message_id uuid,p_emoji text) returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_active_membership(); v_active boolean;
begin
  if not public.is_admitted_to_meeting(p_meeting_id) then raise exception 'Aún no has sido admitido.' using errcode='P0001'; end if;
  if p_emoji not in ('👍','👏','❤️','😂','🎉','🔥') then raise exception 'Reacción no permitida.' using errcode='P0001'; end if;
  if not exists(select 1 from public.meeting_messages where id=p_message_id and meeting_id=p_meeting_id) then raise exception 'No encontramos ese mensaje.' using errcode='P0001'; end if;
  select not active into v_active from public.meeting_message_reactions where message_id=p_message_id and user_id=v_user and emoji=p_emoji;
  v_active:=coalesce(v_active,true);
  insert into public.meeting_message_reactions(meeting_id,message_id,user_id,emoji,active) values(p_meeting_id,p_message_id,v_user,p_emoji,v_active) on conflict(message_id,user_id,emoji) do update set active=excluded.active;
  return jsonb_build_object('messageId',p_message_id,'emoji',p_emoji,'active',v_active,'userId',v_user);
end; $$;

create or replace function public.request_meeting_mute(p_meeting_id uuid,p_user_id uuid) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_host uuid:=public.require_active_membership(); v_command public.meeting_commands;
begin
  if not exists(select 1 from public.meetings where id=p_meeting_id and host_id=v_host and status='ACTIVE') then raise exception 'Solo el anfitrión puede silenciar participantes.' using errcode='P0001'; end if;
  if not exists(select 1 from public.meeting_participants where meeting_id=p_meeting_id and user_id=p_user_id and role='PARTICIPANT' and status='ADMITTED') then raise exception 'El participante ya no está disponible.' using errcode='P0001'; end if;
  insert into public.meeting_commands(meeting_id,issuer_id,target_user_id,command) values(p_meeting_id,v_host,p_user_id,'MUTE') returning * into v_command;
  return jsonb_build_object('id',v_command.id,'meetingId',v_command.meeting_id,'targetUserId',v_command.target_user_id,'command',v_command.command,'expiresAt',v_command.expires_at);
end; $$;

create or replace function public.consume_meeting_command(p_command_id uuid) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_active_membership(); v_command public.meeting_commands;
begin
  update public.meeting_commands set consumed_at=now()
  where id=p_command_id and target_user_id=v_user and consumed_at is null and expires_at>now()
  returning * into v_command;
  if v_command.id is null then return null; end if;
  return jsonb_build_object('id',v_command.id,'meetingId',v_command.meeting_id,'command',v_command.command,'issuerId',v_command.issuer_id);
end; $$;

alter table public.profiles enable row level security;
alter table public.wallets enable row level security;
alter table public.app_settings enable row level security;
alter table public.admin_access_allowlist enable row level security;
alter table public.meetings enable row level security;
alter table public.meeting_participants enable row level security;
alter table public.meeting_invitations enable row level security;
alter table public.meeting_messages enable row level security;
alter table public.meeting_message_reactions enable row level security;
alter table public.notifications enable row level security;
alter table public.meeting_commands enable row level security;
alter table public.meeting_share_links enable row level security;
alter table public.user_session_state enable row level security;
alter table public.calendar_events enable row level security;
alter table public.membership_plans enable row level security;
alter table public.membership_payment_orders enable row level security;
alter table public.memberships enable row level security;
alter table public.digital_products enable row level security;
alter table public.galaxy_store_products enable row level security;
alter table public.meeting_music_tracks enable row level security;
alter table public.platform_reports enable row level security;
alter table public.direct_messages enable row level security;
alter table public.crypto_payment_orders enable row level security;
alter table public.product_entitlements enable row level security;
alter table public.product_download_audit enable row level security;

drop policy if exists profiles_authenticated_read on public.profiles;
create policy profiles_authenticated_read on public.profiles for select to authenticated using (
  status='ACTIVE' and public.is_current_session_valid() and (
    coalesce((auth.jwt()->>'is_anonymous')::boolean,false)=false or id=auth.uid()
  )
);
drop policy if exists calendar_events_active_read on public.calendar_events;
create policy calendar_events_active_read on public.calendar_events for select to authenticated using (
  ends_at>=now()-interval '7 days' and exists(select 1 from public.profiles viewer where viewer.id=auth.uid() and viewer.status='ACTIVE')
);
drop policy if exists wallets_owner_read on public.wallets;
create policy wallets_owner_read on public.wallets for select to authenticated using (user_id=auth.uid());
drop policy if exists meetings_member_read on public.meetings;
create policy meetings_member_read on public.meetings for select to authenticated using (public.is_current_session_valid() and (host_id=auth.uid() or public.is_admitted_to_meeting(id)));
drop policy if exists participants_related_read on public.meeting_participants;
create policy participants_related_read on public.meeting_participants for select to authenticated using (user_id=auth.uid() or exists(select 1 from public.meetings m where m.id=meeting_id and m.host_id=auth.uid()));
drop policy if exists messages_member_read on public.meeting_messages;
create policy messages_member_read on public.meeting_messages for select to authenticated using (public.is_admitted_to_meeting(meeting_id));
drop policy if exists reactions_member_read on public.meeting_message_reactions;
create policy reactions_member_read on public.meeting_message_reactions for select to authenticated using (public.is_admitted_to_meeting(meeting_id));
drop policy if exists notifications_owner_read on public.notifications;
create policy notifications_owner_read on public.notifications for select to authenticated using (user_id=auth.uid());
drop policy if exists membership_plans_authenticated_read on public.membership_plans;
create policy membership_plans_authenticated_read on public.membership_plans for select to authenticated using (active);
drop policy if exists membership_orders_owner_read on public.membership_payment_orders;
create policy membership_orders_owner_read on public.membership_payment_orders for select to authenticated using (user_id=auth.uid());
drop policy if exists memberships_owner_read on public.memberships;
create policy memberships_owner_read on public.memberships for select to authenticated using (user_id=auth.uid());
drop policy if exists digital_products_authenticated_read on public.digital_products;
create policy digital_products_authenticated_read on public.digital_products for select to authenticated using (
  active and exists(select 1 from public.profiles viewer where viewer.id=auth.uid() and viewer.role='ADMIN' and viewer.status='ACTIVE')
);
drop policy if exists galaxy_store_products_authenticated_read on public.galaxy_store_products;
create policy galaxy_store_products_authenticated_read on public.galaxy_store_products for select to authenticated using (
  active and public.is_current_session_valid() and exists(
    select 1 from public.profiles viewer where viewer.id=auth.uid() and viewer.status='ACTIVE'
  )
);
drop policy if exists meeting_music_tracks_authenticated_read on public.meeting_music_tracks;
create policy meeting_music_tracks_authenticated_read on public.meeting_music_tracks for select to authenticated using (
  active and public.is_current_session_valid()
);
drop policy if exists platform_reports_member_read on public.platform_reports;
create policy platform_reports_member_read on public.platform_reports for select to authenticated using (
  public.is_current_session_valid() and (reporter_id=auth.uid() or public.is_platform_reports_controller())
);
drop policy if exists direct_messages_participant_read on public.direct_messages;
create policy direct_messages_participant_read on public.direct_messages for select to authenticated using (
  public.is_current_session_valid() and auth.uid() in (sender_id,recipient_id)
    and public.can_direct_message(sender_id,recipient_id) and created_at>now()-interval '24 hours'
);
drop policy if exists crypto_orders_owner_read on public.crypto_payment_orders;
create policy crypto_orders_owner_read on public.crypto_payment_orders for select to authenticated using (user_id=auth.uid());
drop policy if exists product_entitlements_owner_read on public.product_entitlements;
create policy product_entitlements_owner_read on public.product_entitlements for select to authenticated using (user_id=auth.uid() and revoked_at is null);

drop policy if exists profile_avatars_owner_read on storage.objects;
create policy profile_avatars_owner_read on storage.objects for select to authenticated using (
  bucket_id='profile-avatars' and name=auth.uid()::text||'/profile' and public.is_current_session_valid()
);
drop policy if exists profile_avatars_owner_insert on storage.objects;
create policy profile_avatars_owner_insert on storage.objects for insert to authenticated with check (
  bucket_id='profile-avatars' and name=auth.uid()::text||'/profile' and public.is_current_session_valid()
);
drop policy if exists profile_avatars_owner_update on storage.objects;
create policy profile_avatars_owner_update on storage.objects for update to authenticated using (
  bucket_id='profile-avatars' and name=auth.uid()::text||'/profile' and public.is_current_session_valid()
) with check (
  bucket_id='profile-avatars' and name=auth.uid()::text||'/profile' and public.is_current_session_valid()
);
drop policy if exists profile_avatars_owner_delete on storage.objects;
create policy profile_avatars_owner_delete on storage.objects for delete to authenticated using (
  bucket_id='profile-avatars' and name=auth.uid()::text||'/profile' and public.is_current_session_valid()
);
drop policy if exists profile_avatars_admin_delete on storage.objects;
create policy profile_avatars_admin_delete on storage.objects for delete to authenticated using (
  bucket_id='profile-avatars' and exists(
    select 1 from public.profiles administrator
    where administrator.id=auth.uid() and administrator.role='ADMIN' and administrator.status='ACTIVE'
  )
);

drop policy if exists galaxy_store_products_admin_insert on storage.objects;
create policy galaxy_store_products_admin_insert on storage.objects for insert to authenticated with check (
  bucket_id='galaxy-store-products' and public.is_current_session_valid() and exists(
    select 1 from public.profiles administrator
    where administrator.id=auth.uid() and administrator.role='ADMIN' and administrator.status='ACTIVE'
  )
);
drop policy if exists galaxy_store_products_admin_update on storage.objects;
create policy galaxy_store_products_admin_update on storage.objects for update to authenticated using (
  bucket_id='galaxy-store-products' and public.is_current_session_valid() and exists(
    select 1 from public.profiles administrator
    where administrator.id=auth.uid() and administrator.role='ADMIN' and administrator.status='ACTIVE'
  )
) with check (
  bucket_id='galaxy-store-products' and public.is_current_session_valid() and exists(
    select 1 from public.profiles administrator
    where administrator.id=auth.uid() and administrator.role='ADMIN' and administrator.status='ACTIVE'
  )
);
drop policy if exists galaxy_store_products_admin_delete on storage.objects;
create policy galaxy_store_products_admin_delete on storage.objects for delete to authenticated using (
  bucket_id='galaxy-store-products' and public.is_current_session_valid() and exists(
    select 1 from public.profiles administrator
    where administrator.id=auth.uid() and administrator.role='ADMIN' and administrator.status='ACTIVE'
  )
);

drop policy if exists meeting_music_controller_insert on storage.objects;
create policy meeting_music_controller_insert on storage.objects for insert to authenticated
with check (bucket_id='meeting-music' and public.is_meeting_music_controller());
drop policy if exists meeting_music_controller_delete on storage.objects;
create policy meeting_music_controller_delete on storage.objects for delete to authenticated
using (bucket_id='meeting-music' and public.is_meeting_music_controller());

-- Autoriza canales privados Realtime solo a miembros admitidos de meeting:<uuid>.
drop policy if exists galaxy_meeting_realtime_read on realtime.messages;
create policy galaxy_meeting_realtime_read on realtime.messages for select to authenticated using (
  public.can_access_realtime_topic((select realtime.topic()),realtime.messages.extension)
);
drop policy if exists galaxy_meeting_realtime_write on realtime.messages;
create policy galaxy_meeting_realtime_write on realtime.messages for insert to authenticated with check (
  public.can_access_realtime_topic((select realtime.topic()),realtime.messages.extension)
);

do $$ begin
  alter publication supabase_realtime add table public.meeting_participants;
exception when duplicate_object then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.notifications;
exception when duplicate_object then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.wallets;
exception when duplicate_object then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.profiles;
exception when duplicate_object then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.direct_messages;
exception when duplicate_object then null; end $$;

revoke all on all tables in schema public from anon;
revoke usage on schema public from anon;
alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke execute on functions from public, anon;
revoke execute on function public.touch_updated_at(),public.handle_new_user(),public.require_user(),public.get_turn_provider_config(),public.membership_view(uuid),public.has_active_membership(uuid),public.require_active_membership(),public.get_membership_center(),public.get_crypto_store(),public.activate_membership_from_payment(uuid,text,text,numeric,jsonb),public.confirm_crypto_payment(uuid,text,integer,numeric,jsonb),public.is_admitted_to_meeting(uuid),public.can_access_realtime_topic(text,text),public.meeting_summary(public.meetings,uuid),public.get_current_user(),public.update_profile(text,text,text),public.update_profile_avatar(text),public.get_bootstrap_data(text[]),public.get_my_notifications(integer),public.mark_notification_read(uuid),public.mark_all_notifications_read(),public.create_meeting(text,text,boolean),public.message_view(public.meeting_messages,uuid),public.get_meeting_messages(uuid,integer),public.get_meeting_message(uuid,uuid),public.join_meeting(text,text),public.get_my_meetings(),public.get_meeting_state(uuid),public.update_admission(uuid,uuid,text),public.admit_meeting_participant(uuid,uuid),public.deny_meeting_participant(uuid,uuid),public.set_meeting_locked(uuid,boolean),public.end_meeting(uuid),public.restart_meeting(uuid),public.remove_ended_meeting(uuid),public.get_community_members(text),public.get_meeting_invite_candidates(uuid,text),public.mark_meeting_invitation_seen(uuid),public.invite_to_meeting(uuid,uuid),public.respond_to_meeting_invitation(uuid,text),public.post_meeting_message(uuid,text,uuid),public.react_to_meeting_message(uuid,uuid,text),public.request_meeting_mute(uuid,uuid),public.consume_meeting_command(uuid) from public, anon, authenticated;
grant usage on schema public to authenticated;
grant select on public.profiles,public.wallets,public.meetings,public.meeting_participants,public.meeting_messages,public.meeting_message_reactions,public.notifications,public.membership_plans,public.membership_payment_orders,public.memberships,public.digital_products,public.galaxy_store_products,public.meeting_music_tracks,public.platform_reports,public.direct_messages,public.crypto_payment_orders,public.product_entitlements to authenticated;
grant execute on function public.get_current_user(),public.update_profile(text,text,text),public.update_profile_avatar(text),public.get_bootstrap_data(text[]),public.get_membership_center(),public.get_crypto_store(),public.get_my_notifications(integer),public.mark_notification_read(uuid),public.mark_all_notifications_read(),public.create_meeting(text,text,boolean),public.join_meeting(text,text),public.get_my_meetings(),public.get_meeting_state(uuid),public.admit_meeting_participant(uuid,uuid),public.deny_meeting_participant(uuid,uuid),public.set_meeting_locked(uuid,boolean),public.end_meeting(uuid),public.restart_meeting(uuid),public.remove_ended_meeting(uuid),public.get_community_members(text),public.get_meeting_invite_candidates(uuid,text),public.mark_meeting_invitation_seen(uuid),public.invite_to_meeting(uuid,uuid),public.respond_to_meeting_invitation(uuid,text),public.get_meeting_messages(uuid,integer),public.get_meeting_message(uuid,uuid),public.post_meeting_message(uuid,text,uuid),public.react_to_meeting_message(uuid,uuid,text),public.request_meeting_mute(uuid,uuid),public.consume_meeting_command(uuid) to authenticated;
grant execute on function public.is_admitted_to_meeting(uuid),public.can_access_realtime_topic(text,text) to authenticated;
grant execute on function public.activate_membership_from_payment(uuid,text,text,numeric,jsonb) to service_role;
grant execute on function public.confirm_crypto_payment(uuid,text,integer,numeric,jsonb) to service_role;
grant execute on function public.get_turn_provider_config() to service_role;

revoke execute on function public.claim_user_session(),public.heartbeat_user_session(),public.release_user_session(),
  public.require_admin(),public.is_current_session_valid(),public.get_admin_users(),public.set_user_access(uuid,boolean),
  public.create_meeting_share_link(uuid,integer),public.inspect_meeting_share_link(text),public.redeem_meeting_share_link(text),public.set_participant_mics_locked(uuid,boolean),public.set_meeting_collaboration_enabled(uuid,boolean),
  public.cleanup_old_calendar_events(),public.get_calendar_events(timestamptz,timestamptz),
  public.create_calendar_event(text,text,timestamptz,timestamptz,text,text,date,date,text),public.delete_calendar_meeting(uuid)
from public,anon,authenticated;
grant execute on function public.claim_user_session(),public.heartbeat_user_session(),public.release_user_session(),public.is_current_session_valid(),
  public.get_admin_users(),public.set_user_access(uuid,boolean),
  public.create_meeting_share_link(uuid,integer),public.redeem_meeting_share_link(text),public.set_participant_mics_locked(uuid,boolean),public.set_meeting_collaboration_enabled(uuid,boolean),
  public.get_calendar_events(timestamptz,timestamptz),
  public.create_calendar_event(text,text,timestamptz,timestamptz,text,text,date,date,text),public.delete_calendar_meeting(uuid)
to authenticated;
revoke all on function public.get_galaxy_store(),public.save_galaxy_store_product(uuid,text,text,numeric,text,boolean)
from public,anon,authenticated;
grant execute on function public.get_galaxy_store(),public.save_galaxy_store_product(uuid,text,text,numeric,text,boolean)
to authenticated;
revoke all on function public.is_meeting_music_controller(),public.get_meeting_music_tracks(),
  public.save_meeting_music_track(uuid,text,text,text,text,bigint) from public,anon,authenticated;
grant execute on function public.is_meeting_music_controller(),public.get_meeting_music_tracks(),
  public.save_meeting_music_track(uuid,text,text,text,text,bigint) to authenticated;
revoke all on function public.is_platform_reports_controller(),public.require_registered_member(),public.platform_report_view(public.platform_reports),
  public.create_platform_report(text,text,text),public.get_platform_reports(),public.update_platform_report(uuid,text,text,text),
  public.delete_platform_report(uuid),public.clear_platform_reports(),public.direct_message_view(public.direct_messages),
  public.get_direct_message_contacts(),public.get_direct_messages(uuid,integer),public.send_direct_message(uuid,text),
  public.mark_direct_messages_read(uuid),public.mark_direct_messages_delivered(),public.direct_messages_controller_id(),
  public.can_direct_message(uuid,uuid),public.can_access_direct_message_topic(text),public.cleanup_expired_direct_messages() from public,anon,authenticated;
grant execute on function public.is_platform_reports_controller(),public.create_platform_report(text,text,text),public.get_platform_reports(),
  public.update_platform_report(uuid,text,text,text),public.delete_platform_report(uuid),public.clear_platform_reports(),
  public.get_direct_message_contacts(),public.get_direct_messages(uuid,integer),public.send_direct_message(uuid,text),
  public.mark_direct_messages_read(uuid),public.mark_direct_messages_delivered(),public.can_direct_message(uuid,uuid) to authenticated;
grant usage on schema public to anon;
grant execute on function public.inspect_meeting_share_link(text) to anon,authenticated;

-- Migration: invitation-only registration and membership ledger.
create table if not exists public.registration_invitations (
 id uuid primary key default gen_random_uuid(), email text not null,
 token_hash text not null unique, plan_code text not null references public.membership_plans(code),
 price_usd numeric(12,2) not null, duration_months integer not null,
 referrer_id uuid references public.profiles(id) on delete set null,
 created_by uuid references public.profiles(id) on delete set null,
 created_at timestamptz not null default now(), expires_at timestamptz not null default now()+interval '7 minutes',
 consumed_at timestamptz, revoked_at timestamptz,
 member_id uuid references public.profiles(id) on delete set null
);
alter table public.registration_invitations add column if not exists sent_at timestamptz;
create table if not exists public.membership_ledger (
 id uuid primary key default gen_random_uuid(), invitation_id uuid not null references public.registration_invitations(id),
 beneficiary_id uuid references public.profiles(id) on delete set null,
 member_id uuid references public.profiles(id) on delete set null,
 plan_code text not null, kind text not null check(kind in ('MEMBERSHIP_INCOME','REFERRAL_COMMISSION','MEMBERSHIP_PURCHASE')),
 gross_amount numeric(12,2) not null, amount numeric(12,2) not null,
 membership_expires_at timestamptz not null, created_at timestamptz not null default now(),
 unique(invitation_id,kind)
);
alter table public.registration_invitations enable row level security;
alter table public.membership_ledger enable row level security;
revoke all on public.registration_invitations,public.membership_ledger from anon,authenticated;
grant all on public.registration_invitations,public.membership_ledger to service_role;

create or replace function public.create_registration_invitation(p_email text,p_plan_code text,p_referrer_id uuid default null) returns jsonb
language plpgsql security definer set search_path=public,extensions,auth as $$
declare v_admin uuid:=public.require_admin(); v_plan public.membership_plans; v_token text:=encode(gen_random_bytes(32),'hex'); v_inv public.registration_invitations;
begin
 p_email:=lower(trim(p_email));
 if p_email is null or p_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or length(p_email)>254 then raise exception 'Correo inválido.' using errcode='P0001'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_email,0));
 if exists(select 1 from auth.users where lower(email)=p_email) then raise exception 'Ese correo ya tiene una cuenta.' using errcode='P0001'; end if;
 select * into v_plan from public.membership_plans where code=p_plan_code and active;
 if not found then raise exception 'Selecciona una membresía activa.' using errcode='P0001'; end if;
 if p_referrer_id is not null and not exists(select 1 from public.profiles where id=p_referrer_id and status='ACTIVE') then raise exception 'El referido debe ser una cuenta activa.' using errcode='P0001'; end if;
 if not exists(select 1 from auth.users u join public.profiles p on p.id=u.id where lower(u.email)='elkin56ty@gmail.com') then raise exception 'No existe la cuenta propietaria para recibir los ingresos.' using errcode='P0001'; end if;
 update public.registration_invitations set revoked_at=now() where email=p_email and consumed_at is null and revoked_at is null;
 insert into public.registration_invitations(email,token_hash,plan_code,price_usd,duration_months,referrer_id,created_by)
 values(p_email,encode(digest(v_token,'sha256'),'hex'),v_plan.code,v_plan.price_usd,v_plan.duration_months,p_referrer_id,v_admin) returning * into v_inv;
 return jsonb_build_object('id',v_inv.id,'token',v_token,'email',p_email,'expiresAt',v_inv.expires_at,'planName',v_plan.name);
end; $$;

create or replace function public.get_registration_invitation(p_token text) returns jsonb
language plpgsql stable security definer set search_path=public,extensions as $$
declare v_email text; v_plan_code text; v_plan_name text; v_expires_at timestamptz;
begin
 if coalesce(p_token,'') !~ '^[0-9a-f]{64}$' then raise exception 'Invitación inválida o vencida.' using errcode='P0001'; end if;
 select invitation.email,invitation.plan_code,plan.name,invitation.expires_at
 into v_email,v_plan_code,v_plan_name,v_expires_at
 from public.registration_invitations invitation
 join public.membership_plans plan on plan.code=invitation.plan_code
 where invitation.token_hash=encode(digest(lower(p_token),'sha256'),'hex')
   and invitation.consumed_at is null and invitation.revoked_at is null
   and invitation.expires_at>clock_timestamp();
 if not found then raise exception 'Invitación inválida, utilizada o vencida. Solicita una nueva.' using errcode='P0001'; end if;
 return jsonb_build_object('email',v_email,'plan_code',v_plan_code,'planName',v_plan_name,'expires_at',v_expires_at);
end; $$;

create or replace function public.revoke_registration_invitation(p_token text) returns void
language plpgsql security definer set search_path=public,extensions as $$
declare v_admin uuid:=public.require_admin();
begin
 update public.registration_invitations set revoked_at=now()
 where created_by=v_admin and token_hash=encode(digest(lower(coalesce(p_token,'')),'sha256'),'hex') and consumed_at is null;
end; $$;

-- The mail transport confirms delivery before the referral reward is posted.
-- Repeating this RPC for the same token is safe and never pays twice.
create or replace function public.confirm_registration_invitation_sent(p_token text) returns jsonb
language plpgsql security definer set search_path=public,extensions,auth as $$
declare v_admin uuid:=public.require_admin(); v_inv public.registration_invitations; v_commission numeric(12,2):=0; v_expiry timestamptz;
begin
 if coalesce(p_token,'') !~ '^[0-9a-f]{64}$' then raise exception 'Invitación inválida.' using errcode='P0001'; end if;
 select * into v_inv from public.registration_invitations
 where created_by=v_admin and token_hash=encode(digest(lower(p_token),'sha256'),'hex')
   and consumed_at is null and revoked_at is null and expires_at>clock_timestamp() for update;
 if not found then raise exception 'La invitación ya no está vigente.' using errcode='P0001'; end if;
 if v_inv.sent_at is not null then
   select coalesce(amount,0) into v_commission from public.membership_ledger
   where invitation_id=v_inv.id and kind='REFERRAL_COMMISSION';
   return jsonb_build_object('invitationId',v_inv.id,'sentAt',v_inv.sent_at,'commissionAmount',coalesce(v_commission,0),'referrerId',v_inv.referrer_id);
 end if;
 update public.registration_invitations set sent_at=now() where id=v_inv.id returning * into v_inv;
 if v_inv.referrer_id is not null then
   v_commission:=round(v_inv.price_usd*0.10,2);
   v_expiry:=v_inv.sent_at+make_interval(months=>v_inv.duration_months);
   perform 1 from public.wallets where user_id=v_inv.referrer_id for update;
   insert into public.membership_ledger(invitation_id,beneficiary_id,member_id,plan_code,kind,gross_amount,amount,membership_expires_at)
   values(v_inv.id,v_inv.referrer_id,null,v_inv.plan_code,'REFERRAL_COMMISSION',v_inv.price_usd,v_commission,v_expiry);
   update public.wallets set available_balance=available_balance+v_commission,total_earned=total_earned+v_commission
   where user_id=v_inv.referrer_id;
 end if;
 return jsonb_build_object('invitationId',v_inv.id,'sentAt',v_inv.sent_at,'commissionAmount',v_commission,'referrerId',v_inv.referrer_id);
end; $$;

-- Preserve already-delivered links when upgrading an existing installation and
-- immediately post any referral reward that was still waiting for registration.
do $$
declare v_reward record;
begin
 for v_reward in
   select invitation.* from public.registration_invitations invitation
   where invitation.sent_at is null and invitation.consumed_at is null and invitation.revoked_at is null
     and invitation.expires_at>clock_timestamp() and invitation.referrer_id is not null
     and not exists(select 1 from public.membership_ledger ledger where ledger.invitation_id=invitation.id and ledger.kind='REFERRAL_COMMISSION')
   for update
 loop
   update public.registration_invitations set sent_at=created_at where id=v_reward.id;
   insert into public.membership_ledger(invitation_id,beneficiary_id,member_id,plan_code,kind,gross_amount,amount,membership_expires_at)
   values(v_reward.id,v_reward.referrer_id,null,v_reward.plan_code,'REFERRAL_COMMISSION',v_reward.price_usd,round(v_reward.price_usd*0.10,2),v_reward.created_at+make_interval(months=>v_reward.duration_months));
   update public.wallets set available_balance=available_balance+round(v_reward.price_usd*0.10,2),total_earned=total_earned+round(v_reward.price_usd*0.10,2)
   where user_id=v_reward.referrer_id;
 end loop;
 update public.registration_invitations set sent_at=coalesce(consumed_at,created_at)
 where sent_at is null and (consumed_at is not null or (revoked_at is null and expires_at>clock_timestamp()));
end $$;

-- Runs after the existing profile/wallet trigger, in the same Auth transaction.
-- app_metadata is writable only by the server, never by public signup callers.
create or replace function public.accept_registration_invitation() returns trigger
language plpgsql security definer set search_path=public,extensions,auth as $$
declare v_inv public.registration_invitations; v_owner uuid; v_commission numeric(12,2):=0; v_expiry timestamptz;
begin
 if coalesce(new.is_anonymous,false) then return new; end if;
 select * into v_inv from public.registration_invitations
 where token_hash=encode(digest(coalesce(new.raw_user_meta_data->>'registration_token',''),'sha256'),'hex')
 and email=lower(new.email) and sent_at is not null and consumed_at is null and revoked_at is null and expires_at>clock_timestamp() for update;
 if not found or v_inv.expires_at<=clock_timestamp() then raise exception 'Se requiere una invitación vigente.'; end if;
 select id into v_owner from auth.users where lower(email)='elkin56ty@gmail.com';
 if v_owner is null then raise exception 'Cuenta propietaria no disponible.'; end if;
 v_expiry:=now()+make_interval(months=>v_inv.duration_months);
 select coalesce(amount,0) into v_commission from public.membership_ledger
 where invitation_id=v_inv.id and kind='REFERRAL_COMMISSION';
 v_commission:=coalesce(v_commission,0);
 insert into public.memberships(user_id,plan_code,status,starts_at,expires_at) values(new.id,v_inv.plan_code,'ACTIVE',now(),v_expiry);
 insert into public.membership_ledger(invitation_id,beneficiary_id,member_id,plan_code,kind,gross_amount,amount,membership_expires_at)
 values(v_inv.id,v_owner,new.id,v_inv.plan_code,'MEMBERSHIP_INCOME',v_inv.price_usd,v_inv.price_usd-v_commission,v_expiry);
 update public.membership_ledger set member_id=new.id,membership_expires_at=v_expiry
 where invitation_id=v_inv.id and kind='REFERRAL_COMMISSION';
 insert into public.membership_ledger(invitation_id,beneficiary_id,member_id,plan_code,kind,gross_amount,amount,membership_expires_at)
 values(v_inv.id,new.id,new.id,v_inv.plan_code,'MEMBERSHIP_PURCHASE',v_inv.price_usd,-v_inv.price_usd,v_expiry);
 -- Lock balances in a deterministic order for concurrent registrations.
 perform 1 from public.wallets where user_id=v_owner for update;
 update public.wallets set available_balance=available_balance+v_inv.price_usd-v_commission,total_earned=total_earned+v_inv.price_usd-v_commission where user_id=v_owner;
 update public.wallets set total_spent=total_spent+v_inv.price_usd where user_id=new.id;
 update public.registration_invitations set consumed_at=now(),member_id=new.id where id=v_inv.id;
 return new;
end; $$;
drop trigger if exists zz_accept_registration_invitation on auth.users;
create trigger zz_accept_registration_invitation after insert on auth.users
for each row when (not new.is_anonymous) execute function public.accept_registration_invitation();

create or replace function public.get_wallet_activity() returns jsonb
language plpgsql stable security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_user();
begin
 return jsonb_build_object('wallet',(public.get_current_user())->'wallet','entries',coalesce((
 select jsonb_agg(jsonb_build_object('id',l.id,'kind',l.kind,'amount',l.amount,'grossAmount',l.gross_amount,
 'planCode',l.plan_code,'memberName',coalesce(p.name,i.email,'Usuario eliminado'),'createdAt',l.created_at,
 'expiresAt',coalesce(m.expires_at,l.membership_expires_at),'invitationEmail',i.email,
 'registrationPending',l.kind='REFERRAL_COMMISSION' and l.member_id is null and i.consumed_at is null,
 'memberDeleted',l.member_id is null and i.consumed_at is not null) order by l.created_at desc)
 from public.membership_ledger l join public.registration_invitations i on i.id=l.invitation_id
 left join public.profiles p on p.id=l.member_id left join public.memberships m on m.user_id=l.member_id
 where l.beneficiary_id=v_user),'[]'::jsonb));
end; $$;

-- Owner-only accounting reset. It preserves accounts and active memberships,
-- but clears every wallet balance, its ledger history and pending test links.
create or replace function public.reset_wallet_accounting() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_admin uuid:=public.require_admin(); v_wallets integer:=0; v_entries integer:=0; v_invitations integer:=0;
begin
 if not exists(select 1 from auth.users where id=v_admin and lower(email)='elkin56ty@gmail.com') then
   raise exception 'Solo la cuenta propietaria puede reiniciar la contabilidad.' using errcode='42501';
 end if;
 perform 1 from public.wallets order by user_id for update;
 select count(*)::integer into v_entries from public.membership_ledger;
 delete from public.membership_ledger;
 update public.wallets set available_balance=0,pending_balance=0,total_earned=0,total_spent=0,updated_at=now();
 get diagnostics v_wallets=row_count;
 update public.registration_invitations set revoked_at=coalesce(revoked_at,now())
 where consumed_at is null and revoked_at is null;
 get diagnostics v_invitations=row_count;
 return jsonb_build_object('walletsReset',v_wallets,'entriesDeleted',v_entries,'invitationsRevoked',v_invitations,'resetAt',now());
end; $$;

create or replace function public.delete_registered_user(p_user_id uuid) returns void
language plpgsql security definer set search_path=public,auth as $$
declare v_admin uuid:=public.require_admin();
begin
 if p_user_id=v_admin or exists(select 1 from public.profiles where id=p_user_id and role='ADMIN') then raise exception 'No puedes eliminar una cuenta administradora.' using errcode='P0001'; end if;
 delete from public.membership_ledger where beneficiary_id=p_user_id;
 -- Entitlements RESTRICT deletion of their source payment order. Remove them
 -- before Auth cascades into crypto_payment_orders, regardless of trigger order.
 delete from public.product_entitlements where user_id=p_user_id;
 delete from public.calendar_events where created_by=p_user_id;
 delete from public.meeting_messages where sender_id=p_user_id;
 delete from public.meetings where host_id=p_user_id;
 delete from public.registration_invitations where email=(select lower(email) from auth.users where id=p_user_id) and consumed_at is null;
 update public.registration_invitations set email='deleted-'||id::text,token_hash='deleted-'||id::text where member_id=p_user_id;
 delete from auth.users where id=p_user_id;
end; $$;
revoke all on function public.create_registration_invitation(text,text,uuid),public.get_registration_invitation(text),public.revoke_registration_invitation(text),public.confirm_registration_invitation_sent(text),public.accept_registration_invitation(),public.get_wallet_activity(),public.reset_wallet_accounting(),public.delete_registered_user(uuid) from public,anon,authenticated;
grant usage on schema public to anon;
grant execute on function public.get_registration_invitation(text) to anon,authenticated;
grant execute on function public.create_registration_invitation(text,text,uuid),public.revoke_registration_invitation(text),public.confirm_registration_invitation_sent(text),public.get_wallet_activity(),public.reset_wallet_accounting(),public.delete_registered_user(uuid) to authenticated;

commit;

begin;

create table if not exists public.trading_pnl_entries (
  user_id uuid not null references public.profiles(id) on delete cascade,
  trading_date date not null,
  amount_usd numeric(14,2) not null check (abs(amount_usd) <= 99999999.99),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id,trading_date),
  check (extract(isodow from trading_date) between 1 and 5)
);

create index if not exists trading_pnl_entries_user_date_idx
on public.trading_pnl_entries(user_id,trading_date desc);

drop trigger if exists trading_pnl_entries_touch_updated_at on public.trading_pnl_entries;
create trigger trading_pnl_entries_touch_updated_at before update on public.trading_pnl_entries
for each row execute function public.touch_updated_at();

create or replace function public.is_trading_pnl_controller() returns boolean
language sql stable security definer set search_path=public,auth as $$
  select exists(
    select 1 from auth.users account join public.profiles profile on profile.id=account.id
    where account.id=auth.uid() and lower(account.email)='elkin56ty@gmail.com'
      and profile.status='ACTIVE' and not profile.is_guest
  );
$$;

drop function if exists public.get_trading_pnl(date);
create or replace function public.get_trading_pnl(p_month date default current_date,p_user_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path=public,auth as $$
declare
  v_requester uuid:=public.require_registered_member();
  v_controller boolean:=public.is_trading_pnl_controller();
  v_target uuid:=coalesce(p_user_id,v_requester);
  v_month date:=date_trunc('month',coalesce(p_month,current_date))::date;
  v_profile public.profiles;
begin
  if v_target<>v_requester and not v_controller then
    raise exception 'Solo puedes consultar tu propio PNL.' using errcode='P0001';
  end if;
  select * into v_profile from public.profiles where id=v_target and not is_guest;
  if v_profile.id is null then
    raise exception 'El usuario registrado ya no esta disponible.' using errcode='P0001';
  end if;
  return jsonb_build_object(
    'month',to_char(v_month,'YYYY-MM-DD'),
    'canReview',v_controller,
    'viewingUser',jsonb_build_object('id',v_profile.id,'name',v_profile.name,'username',v_profile.username,'status',v_profile.status,'isSelf',v_target=v_requester),
    'users',case when v_controller then coalesce((
      select jsonb_agg(jsonb_build_object('id',profile.id,'name',profile.name,'username',profile.username,'status',profile.status) order by profile.name,profile.username)
      from public.profiles profile where not profile.is_guest
    ),'[]'::jsonb) else '[]'::jsonb end,
    'entries',coalesce((
      select jsonb_agg(jsonb_build_object(
        'date',to_char(entry.trading_date,'YYYY-MM-DD'),
        'amountUsd',entry.amount_usd,
        'updatedAt',entry.updated_at
      ) order by entry.trading_date)
      from public.trading_pnl_entries entry
      where entry.user_id=v_target
        and entry.trading_date>=v_month
        and entry.trading_date<(v_month+interval '1 month')::date
    ),'[]'::jsonb),
    'history',coalesce((
      select jsonb_agg(jsonb_build_object(
        'month',to_char(summary.month_start,'YYYY-MM-DD'),
        'totalUsd',summary.total_usd,
        'tradingDays',summary.trading_days,
        'winningDays',summary.winning_days,
        'losingDays',summary.losing_days
      ) order by summary.month_start desc)
      from (
        select date_trunc('month',entry.trading_date)::date month_start,
          sum(entry.amount_usd) total_usd,
          count(*)::integer trading_days,
          count(*) filter(where entry.amount_usd>0)::integer winning_days,
          count(*) filter(where entry.amount_usd<0)::integer losing_days
        from public.trading_pnl_entries entry
        where entry.user_id=v_target
        group by 1
        order by 1 desc
        limit 24
      ) summary
    ),'[]'::jsonb)
  );
end; $$;

create or replace function public.save_trading_pnl(p_trading_date date,p_amount_usd numeric) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare
  v_user uuid:=public.require_registered_member();
  v_entry public.trading_pnl_entries;
begin
  if p_trading_date is null or p_amount_usd is null then
    raise exception 'Indica la fecha y el resultado en dÃ³lares.' using errcode='P0001';
  end if;
  if p_trading_date>current_date then
    raise exception 'No puedes registrar resultados futuros.' using errcode='P0001';
  end if;
  if extract(isodow from p_trading_date) not between 1 and 5 then
    raise exception 'El registro PNL estÃ¡ disponible de lunes a viernes.' using errcode='P0001';
  end if;
  if abs(p_amount_usd)>99999999.99 then
    raise exception 'El importe supera el lÃ­mite permitido.' using errcode='P0001';
  end if;
  insert into public.trading_pnl_entries(user_id,trading_date,amount_usd)
  values(v_user,p_trading_date,round(p_amount_usd,2))
  on conflict(user_id,trading_date) do update set amount_usd=excluded.amount_usd,updated_at=now()
  returning * into v_entry;
  return jsonb_build_object(
    'date',to_char(v_entry.trading_date,'YYYY-MM-DD'),
    'amountUsd',v_entry.amount_usd,
    'updatedAt',v_entry.updated_at
  );
end; $$;

create or replace function public.delete_trading_pnl(p_trading_date date) returns boolean
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member();
begin
  delete from public.trading_pnl_entries
  where user_id=v_user and trading_date=p_trading_date;
  return found;
end; $$;

alter table public.trading_pnl_entries enable row level security;

drop policy if exists trading_pnl_entries_owner_read on public.trading_pnl_entries;
create policy trading_pnl_entries_owner_read on public.trading_pnl_entries for select to authenticated
using (public.is_current_session_valid() and user_id=auth.uid());

drop policy if exists trading_pnl_entries_owner_insert on public.trading_pnl_entries;
create policy trading_pnl_entries_owner_insert on public.trading_pnl_entries for insert to authenticated
with check (public.is_current_session_valid() and user_id=auth.uid());

drop policy if exists trading_pnl_entries_owner_update on public.trading_pnl_entries;
create policy trading_pnl_entries_owner_update on public.trading_pnl_entries for update to authenticated
using (public.is_current_session_valid() and user_id=auth.uid())
with check (public.is_current_session_valid() and user_id=auth.uid());

drop policy if exists trading_pnl_entries_owner_delete on public.trading_pnl_entries;
create policy trading_pnl_entries_owner_delete on public.trading_pnl_entries for delete to authenticated
using (public.is_current_session_valid() and user_id=auth.uid());

revoke all on table public.trading_pnl_entries from anon,authenticated;
revoke all on function public.is_trading_pnl_controller(),public.get_trading_pnl(date,uuid),public.save_trading_pnl(date,numeric),public.delete_trading_pnl(date) from public,anon,authenticated;
grant execute on function public.get_trading_pnl(date,uuid),public.save_trading_pnl(date,numeric),public.delete_trading_pnl(date) to authenticated;

commit;

-- Administrative profile editing and Web Push (2026-11-05).
begin;

create extension if not exists pg_net with schema extensions;

create or replace function public.is_profile_owner_admin() returns boolean
language sql stable security definer set search_path=public,auth as $$
  select public.is_current_session_valid() and exists(
    select 1 from auth.users u join public.profiles p on p.id=u.id
    where u.id=auth.uid() and lower(u.email)='elkin56ty@gmail.com' and p.role='ADMIN' and p.status='ACTIVE'
  );
$$;

create or replace function public.admin_update_user_profile(p_user_id uuid,p_name text,p_avatar text default null) returns jsonb
language plpgsql security definer set search_path=public,auth,storage as $$
declare v_admin uuid:=public.require_admin(); v_profile public.profiles; v_name text:=trim(coalesce(p_name,''));
begin
  if not public.is_profile_owner_admin() then raise exception 'Solo Elkin puede editar usuarios.' using errcode='42501'; end if;
  if char_length(v_name) not between 2 and 100 then raise exception 'El nombre debe tener entre 2 y 100 caracteres.' using errcode='P0001'; end if;
  select * into v_profile from public.profiles where id=p_user_id and status<>'DELETED' and not is_guest for update;
  if not found then raise exception 'No encontramos ese usuario.' using errcode='P0001'; end if;
  if p_avatar is not null and p_avatar<>'' then
    if p_avatar !~ ('^'||p_user_id::text||'/admin-[0-9a-f-]{36}\?v=[0-9]{13}$') or not exists(
      select 1 from storage.objects where bucket_id='profile-avatars' and name=split_part(p_avatar,'?',1)
    ) then raise exception 'Primero debes subir una foto valida para este usuario.' using errcode='P0001'; end if;
  end if;
  update public.profiles set name=v_name,avatar=coalesce(p_avatar,avatar) where id=p_user_id returning * into v_profile;
  return jsonb_build_object('id',v_profile.id,'name',v_profile.name,'avatar',v_profile.avatar);
end; $$;

create or replace function public.can_upload_admin_avatar(p_path text) returns boolean
language sql stable security definer set search_path=public,auth as $$
  select public.is_profile_owner_admin() and p_path ~ '^[0-9a-f-]{36}/admin-[0-9a-f-]{36}$'
    and exists(select 1 from public.profiles p where p.id::text=split_part(p_path,'/',1) and p.status<>'DELETED' and not p.is_guest);
$$;
drop policy if exists profile_avatars_owner_admin_insert on storage.objects;
create policy profile_avatars_owner_admin_insert on storage.objects for insert to authenticated with check (
  bucket_id='profile-avatars' and public.can_upload_admin_avatar(name)
);

create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  endpoint text not null unique,
  subscription jsonb not null,
  updated_at timestamptz not null default now()
);
alter table public.push_subscriptions enable row level security;
revoke all on public.push_subscriptions from public,anon,authenticated;
grant all on public.push_subscriptions to service_role;

create or replace function public.get_push_config() returns jsonb
language plpgsql stable security definer set search_path=public,auth as $$
begin
  perform public.require_registered_member();
  return jsonb_build_object('publicKey',coalesce((select value->>'publicKey' from public.app_settings where key='web_push'),'') );
end; $$;

create or replace function public.save_push_subscription(p_subscription jsonb) returns void
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_endpoint text:=p_subscription->>'endpoint';
begin
  if v_endpoint is null or char_length(v_endpoint)>2048 or v_endpoint !~ '^https://(fcm\.googleapis\.com|([a-z0-9-]+\.)*push\.services\.mozilla\.com|web\.push\.apple\.com|([a-z0-9-]+\.)*notify\.windows\.com)/[^[:space:]]+$'
    or coalesce(p_subscription#>>'{keys,p256dh}','') !~ '^[A-Za-z0-9_-]{87}=?$'
    or coalesce(p_subscription#>>'{keys,auth}','') !~ '^[A-Za-z0-9_-]{22}(==)?$' then
    raise exception 'La suscripcion de notificaciones no es valida.' using errcode='P0001';
  end if;
  -- A shared device belongs only to the account currently using it.
  insert into public.push_subscriptions(user_id,endpoint,subscription)
  values(v_user,v_endpoint,jsonb_build_object('endpoint',v_endpoint,'keys',p_subscription->'keys'))
  on conflict(endpoint) do update set user_id=excluded.user_id,subscription=excluded.subscription,updated_at=now();
end; $$;

create or replace function public.remove_push_subscription(p_endpoint text) returns void
language plpgsql security definer set search_path=public,auth as $$
begin delete from public.push_subscriptions where user_id=auth.uid() and endpoint=p_endpoint; end; $$;

create table if not exists public.push_delivery_jobs (
  id uuid primary key default gen_random_uuid(),
  notification_id uuid not null references public.notifications(id) on delete cascade,
  subscription_id uuid not null references public.push_subscriptions(id) on delete cascade,
  attempts integer not null default 0,
  leased_until timestamptz not null default now(),
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  unique(notification_id,subscription_id)
);
create index if not exists push_delivery_jobs_pending_idx on public.push_delivery_jobs(leased_until) where sent_at is null and attempts<5;
alter table public.push_delivery_jobs enable row level security;
revoke all on public.push_delivery_jobs from public,anon,authenticated;
grant all on public.push_delivery_jobs to service_role;

create or replace function public.dispatch_pending_push() returns void
language plpgsql security definer set search_path=public,vault,net as $$
declare v_secret text; v_url text;
begin
  select decrypted_secret into v_secret from vault.decrypted_secrets where name='galaxy_push_dispatch_secret' limit 1;
  select decrypted_secret into v_url from vault.decrypted_secrets where name='galaxy_push_dispatch_url' limit 1;
  if v_secret is null or v_url is null then return; end if;
  if not exists(select 1 from public.push_delivery_jobs where sent_at is null and attempts<5 and leased_until<=now()) then return; end if;
  perform net.http_post(url:=v_url,headers:=jsonb_build_object('Content-Type','application/json','x-galaxy-push-secret',v_secret),body:='{}'::jsonb,timeout_milliseconds:=10000);
end; $$;

create or replace function public.queue_notification_push() returns trigger
language plpgsql security definer set search_path=public as $$
begin
  if new.type in ('DIRECT_MESSAGE','MEETING_AVAILABLE','MEETING_INVITE','MEETING_ADMITTED') then
    insert into public.push_delivery_jobs(notification_id,subscription_id)
    select new.id,s.id from public.push_subscriptions s join public.profiles p on p.id=s.user_id
    where s.user_id=new.user_id and p.status='ACTIVE' and not p.is_guest on conflict do nothing;
    perform public.dispatch_pending_push();
  end if;
  return new;
end; $$;
drop trigger if exists notification_web_push on public.notifications;
create trigger notification_web_push after insert on public.notifications for each row execute function public.queue_notification_push();

create or replace function public.notify_owner_direct_message() returns trigger
language plpgsql security definer set search_path=public,auth as $$
begin
  if exists(select 1 from auth.users where id=new.sender_id and lower(email)='elkin56ty@gmail.com') then
    insert into public.notifications(user_id,actor_id,type,title,body,resource_type,resource_id,direct_message_id)
    values(new.recipient_id,new.sender_id,'DIRECT_MESSAGE','Nuevo mensaje de Elkin',left(new.body,180),'DirectMessage',new.id,new.id);
  end if;
  return new;
end; $$;
alter table public.notifications add column if not exists direct_message_id uuid references public.direct_messages(id) on delete cascade;
drop trigger if exists owner_direct_message_notification on public.direct_messages;
create trigger owner_direct_message_notification after insert on public.direct_messages for each row execute function public.notify_owner_direct_message();

create or replace function public.sync_direct_message_notification_read() returns trigger
language plpgsql security definer set search_path=public as $$
begin
  if new.read_at is not null then update public.notifications set read_at=new.read_at where direct_message_id=new.id and read_at is null; end if;
  return new;
end; $$;
drop trigger if exists direct_message_notification_read on public.direct_messages;
create trigger direct_message_notification_read after update of read_at on public.direct_messages for each row execute function public.sync_direct_message_notification_read();

create table if not exists public.meeting_push_announcements (
  meeting_id uuid not null references public.meetings(id) on delete cascade,
  starts_at timestamptz not null,
  primary key(meeting_id,starts_at)
);
alter table public.meeting_push_announcements enable row level security;
revoke all on public.meeting_push_announcements from public,anon,authenticated;

-- Do not broadcast old rooms when installing this update.
insert into public.meeting_push_announcements(meeting_id,starts_at)
select id,starts_at from public.meetings where starts_at<=now()
and not exists(select 1 from public.app_settings where key='web_push_installed') on conflict do nothing;
insert into public.app_settings(key,value,is_secret) values('web_push_installed','true'::jsonb,true) on conflict do nothing;

create or replace function public.announce_available_meetings(p_meeting_id uuid default null) returns void
language plpgsql security definer set search_path=public,auth as $$
declare v_meeting public.meetings;
begin
  for v_meeting in select m.* from public.meetings m join auth.users u on u.id=m.host_id
    where lower(u.email)='elkin56ty@gmail.com' and m.status='ACTIVE' and not m.locked and m.starts_at<=now()
    and (m.scheduled_ends_at is null or m.scheduled_ends_at>now()) and (p_meeting_id is null or m.id=p_meeting_id)
    and not exists(select 1 from public.meeting_push_announcements a where a.meeting_id=m.id and a.starts_at=m.starts_at)
  loop
    insert into public.meeting_push_announcements(meeting_id,starts_at) values(v_meeting.id,v_meeting.starts_at) on conflict do nothing;
    if found then
      insert into public.notifications(user_id,actor_id,type,title,body,resource_type,resource_id)
      select p.id,v_meeting.host_id,'MEETING_AVAILABLE','Tu reunion ya esta disponible',v_meeting.title,'Meeting',v_meeting.id
      from public.profiles p where p.status='ACTIVE' and not p.is_guest and p.id<>v_meeting.host_id;
    end if;
  end loop;
end; $$;
create or replace function public.notify_available_meeting() returns trigger
language plpgsql security definer set search_path=public as $$
begin perform public.announce_available_meetings(new.id); return new; end; $$;
drop trigger if exists meeting_available_notification on public.meetings;
create trigger meeting_available_notification after insert or update of status,starts_at,locked on public.meetings for each row execute function public.notify_available_meeting();

create or replace function public.claim_push_delivery_jobs() returns table(job_id uuid,subscription_id uuid,subscription jsonb,notification jsonb)
language sql security definer set search_path=public as $$
  with candidates as (
    select j.id from public.push_delivery_jobs j
    join public.push_subscriptions s on s.id=j.subscription_id
    join public.notifications n on n.id=j.notification_id and n.user_id=s.user_id
    join public.profiles p on p.id=s.user_id
    left join public.meetings m on m.id=n.resource_id and n.resource_type='Meeting'
    where j.sent_at is null and j.attempts<5 and j.leased_until<=now()
    and n.read_at is null and n.created_at>now()-interval '24 hours' and p.status='ACTIVE' and not p.is_guest
    and (n.resource_type<>'Meeting' or (m.status='ACTIVE' and not m.locked and (m.scheduled_ends_at is null or m.scheduled_ends_at>now())))
    order by j.created_at limit 50 for update of j skip locked
  ), claimed as (
    update public.push_delivery_jobs j set attempts=j.attempts+1,leased_until=now()+interval '2 minutes'
    from candidates c where j.id=c.id returning j.*
  ) select c.id,s.id,s.subscription,jsonb_build_object('id',n.id,'type',n.type,'title',n.title,'body',n.body,'actorId',n.actor_id,
    'meetingId',m.id,'roomCode',m.room_code,'userId',n.user_id)
  from claimed c join public.push_subscriptions s on s.id=c.subscription_id
  join public.notifications n on n.id=c.notification_id left join public.meetings m on m.id=n.resource_id and n.resource_type='Meeting';
$$;

revoke execute on function public.is_profile_owner_admin(),public.can_upload_admin_avatar(text),public.admin_update_user_profile(uuid,text,text),public.get_push_config(),public.save_push_subscription(jsonb),public.remove_push_subscription(text),public.dispatch_pending_push(),public.queue_notification_push(),public.notify_owner_direct_message(),public.announce_available_meetings(uuid),public.notify_available_meeting(),public.claim_push_delivery_jobs() from public,anon,authenticated;
revoke execute on function public.sync_direct_message_notification_read() from public,anon,authenticated;
grant execute on function public.is_profile_owner_admin(),public.can_upload_admin_avatar(text),public.admin_update_user_profile(uuid,text,text),public.get_push_config(),public.save_push_subscription(jsonb),public.remove_push_subscription(text) to authenticated;
grant execute on function public.claim_push_delivery_jobs() to service_role;

do $$
begin
  if exists(select 1 from pg_extension where extname='pg_cron') then
    if exists(select 1 from cron.job where jobname='galaxy-web-push') then perform cron.unschedule('galaxy-web-push'); end if;
    perform cron.schedule('galaxy-web-push','* * * * *','select public.announce_available_meetings(); select public.dispatch_pending_push(); delete from public.push_delivery_jobs where created_at<now()-interval ''2 days'';');
  end if;
end $$;

notify pgrst, 'reload schema';
commit;

-- Black Galaxy Trade server scanner.
begin;

create table if not exists public.scanner_streams (
  id text primary key check (id='xauusd-5m'),
  enabled boolean not null default false,
  provider text check (provider='gold-api'),
  settings jsonb not null default '{"symbol":"XAUUSD","timeframeMinutes":5,"atrPeriod":10,"multiplier":3,"useRma":true,"pipSize":0.01,"tpStepPips":500}',
  runtime jsonb not null default '{}',
  lease_id uuid,
  lease_until timestamptz,
  next_poll_at timestamptz not null default now(),
  last_error text,
  tracking_started_at timestamptz,
  updated_at timestamptz not null default now()
);
insert into public.scanner_streams(id) values('xauusd-5m') on conflict do nothing;
create table if not exists public.scanner_trades (
  id uuid primary key default gen_random_uuid(),
  stream_id text not null references public.scanner_streams(id),
  trade_key text not null unique,
  bar_at timestamptz not null,
  side text not null check (side in ('BUY','SELL')),
  status text not null check (status in ('OPEN','CLOSED')),
  outcome text check (outcome in ('WIN','SL','IGNORED')),
  payload jsonb not null,
  created_at timestamptz not null default now(),
  unique(stream_id,bar_at)
);
create table if not exists public.scanner_events (
  id uuid primary key default gen_random_uuid(),
  trade_id uuid not null references public.scanner_trades(id) on delete cascade,
  type text not null check (type in ('SIGNAL','TP1','TP2','TP3','SL')),
  occurred_at timestamptz not null,
  payload jsonb not null,
  unique(trade_id,type)
);
alter table public.scanner_streams enable row level security;
alter table public.scanner_trades enable row level security;
alter table public.scanner_events enable row level security;
revoke all on public.scanner_streams,public.scanner_trades,public.scanner_events from public,anon,authenticated;
grant all on public.scanner_streams,public.scanner_trades,public.scanner_events to service_role;

-- A lease prevents concurrent invocations from fetching or publishing twice.
create or replace function public.claim_scanner_tick() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_stream public.scanner_streams; v_lease uuid:=gen_random_uuid();
begin
  select * into v_stream from public.scanner_streams where id='xauusd-5m' and enabled and provider is not null
    and next_poll_at<=now() and coalesce(lease_until,'-infinity')<=now() for update skip locked;
  if not found then return null; end if;
  update public.scanner_streams set lease_id=v_lease,lease_until=now()+interval '90 seconds',
    next_poll_at=now()+interval '29 seconds' where id=v_stream.id;
  return jsonb_build_object('lease',v_lease,'provider',v_stream.provider,'settings',v_stream.settings,'runtime',v_stream.runtime);
end; $$;

create or replace function public.complete_scanner_tick(p_lease uuid,p_provider text,p_settings jsonb,p_runtime jsonb,p_trades jsonb default '[]',p_events jsonb default '[]') returns boolean
language plpgsql security definer set search_path=public as $$
declare v_stream public.scanner_streams; v_trade jsonb; v_event jsonb; v_trade_id uuid; v_event_id uuid;
  v_payload jsonb; v_detected timestamptz; v_bar timestamptz; v_body text; v_title text;
begin
  select * into v_stream from public.scanner_streams where id='xauusd-5m' for update;
  if not found or not v_stream.enabled or v_stream.lease_id is distinct from p_lease
    or v_stream.provider is distinct from p_provider or v_stream.settings is distinct from p_settings then return false; end if;
  if jsonb_typeof(p_runtime) is distinct from 'object' or octet_length(p_runtime::text)>65536 then raise exception 'Invalid scanner state'; end if;
  if jsonb_typeof(p_trades) is distinct from 'array' or jsonb_array_length(p_trades)>2
    or jsonb_typeof(p_events) is distinct from 'array' or jsonb_array_length(p_events)>5 then raise exception 'Invalid scanner batch'; end if;
  for v_trade in select value from jsonb_array_elements(p_trades) loop
    v_detected:=(v_trade->>'detectedAt')::timestamptz; v_bar:=(v_trade->>'barAt')::timestamptz;
    if v_trade->>'symbol' is distinct from 'XAUUSD' or v_trade->>'source' is distinct from p_provider
      or coalesce(v_trade->>'side','') not in ('BUY','SELL') or coalesce(v_trade->>'status','') not in ('OPEN','CLOSED')
      or v_trade->>'key' is null or v_detected is null or v_bar is null
      or (v_trade->>'timeframeMinutes')::integer is distinct from 5
      or jsonb_typeof(v_trade->'entry') is distinct from 'number' or jsonb_typeof(v_trade->'sl') is distinct from 'number'
      or jsonb_typeof(v_trade->'tp1') is distinct from 'number' or jsonb_typeof(v_trade->'tp2') is distinct from 'number'
      or jsonb_typeof(v_trade->'tp3') is distinct from 'number' then raise exception 'Invalid scanner trade'; end if;
    insert into public.scanner_trades(stream_id,trade_key,bar_at,side,status,outcome,payload)
      values(v_stream.id,v_trade->>'key',v_bar,v_trade->>'side',v_trade->>'status',v_trade->>'outcome',v_trade)
      on conflict(trade_key) do update set status=excluded.status,outcome=excluded.outcome,payload=excluded.payload;
  end loop;
  for v_event in select value from jsonb_array_elements(p_events) loop
    v_payload:=v_event->'payload'; v_detected:=(v_event->>'occurredAt')::timestamptz;
    if coalesce(v_event->>'type','') not in ('SIGNAL','TP1','TP2','TP3','SL') or v_detected is null
      or v_detected<now()-interval '2 minutes' or v_detected>now()+interval '15 seconds' then raise exception 'Invalid scanner event'; end if;
    select id into v_trade_id from public.scanner_trades where stream_id=v_stream.id and trade_key=v_event->>'tradeKey';
    if v_trade_id is null then raise exception 'Missing scanner trade'; end if;
    insert into public.scanner_events(trade_id,type,occurred_at,payload) values(v_trade_id,v_event->>'type',v_detected,v_payload)
      on conflict(trade_id,type) do nothing returning id into v_event_id;
    if v_event_id is not null then
      v_body:='Entrada '||round((v_payload->>'entry')::numeric,3)||' | SL '||round((v_payload->>'sl')::numeric,3)
        ||' | TP1 '||round((v_payload->>'tp1')::numeric,3)||' | TP2 '||round((v_payload->>'tp2')::numeric,3)||' | TP3 '||round((v_payload->>'tp3')::numeric,3);
      v_title:=(case when v_event->>'type'='SIGNAL' then v_payload->>'side' when v_event->>'type'='SL' and v_payload->>'outcome'='WIN' then 'SL tras TP · sin descuento' else v_event->>'type' end)||' XAUUSD · 5m';
      insert into public.notifications(user_id,type,title,body,resource_type,resource_id)
        select p.id,'SCANNER_SIGNAL',v_title,v_body,'ScannerEvent',v_event_id
        from public.profiles p where p.status='ACTIVE' and not p.is_guest and public.has_active_membership(p.id);
    end if;
  end loop;
  if jsonb_array_length(p_events)>0 then perform public.dispatch_pending_push(); end if;
  update public.scanner_streams set runtime=p_runtime,lease_id=null,lease_until=null,last_error=null,updated_at=now() where id=v_stream.id;
  return true;
end; $$;

create or replace function public.checkpoint_scanner_history(p_lease uuid,p_cache jsonb) returns boolean
language plpgsql security definer set search_path=public as $$
begin
  if jsonb_typeof(p_cache) is distinct from 'object' or octet_length(p_cache::text)>32768 then raise exception 'Invalid history cache'; end if;
  update public.scanner_streams set runtime=jsonb_set(runtime,'{bootstrap}',p_cache),updated_at=now()
    where id='xauusd-5m' and lease_id=p_lease and enabled;
  return found;
end; $$;

create or replace function public.fail_scanner_tick(p_lease uuid,p_code text) returns void
language sql security definer set search_path=public as $$
  update public.scanner_streams set lease_id=null,lease_until=null,last_error=left(p_code,80),updated_at=now()
  where id='xauusd-5m' and lease_id=p_lease;
$$;

-- Existing message/meeting triggers remain unchanged. Only scanner notices use
-- this additional queue hook; the publisher dispatches once after the fan-out.
create or replace function public.queue_scanner_signal_push() returns trigger
language plpgsql security definer set search_path=public as $$
begin
  if new.type='SCANNER_SIGNAL' then
    insert into public.push_delivery_jobs(notification_id,subscription_id)
      select new.id,s.id from public.push_subscriptions s join public.profiles p on p.id=s.user_id
      where s.user_id=new.user_id and p.status='ACTIVE' and not p.is_guest and public.has_active_membership(p.id)
      on conflict do nothing;
  end if;
  return new;
end; $$;
drop trigger if exists scanner_signal_web_push on public.notifications;
create trigger scanner_signal_web_push after insert on public.notifications for each row execute function public.queue_scanner_signal_push();

-- Preserve existing delivery rules; scanner events additionally expire after
-- five minutes and recheck membership before a queued job is actually sent.
create or replace function public.claim_push_delivery_jobs() returns table(job_id uuid,subscription_id uuid,subscription jsonb,notification jsonb)
language sql security definer set search_path=public as $$
  with candidates as (
    select j.id from public.push_delivery_jobs j
    join public.push_subscriptions s on s.id=j.subscription_id
    join public.notifications n on n.id=j.notification_id and n.user_id=s.user_id
    join public.profiles p on p.id=s.user_id
    left join public.meetings m on m.id=n.resource_id and n.resource_type='Meeting'
    where j.sent_at is null and j.attempts<5 and j.leased_until<=now()
    and n.read_at is null and n.created_at>now()-interval '24 hours' and p.status='ACTIVE' and not p.is_guest
    and (n.resource_type<>'Meeting' or (m.status='ACTIVE' and not m.locked and (m.scheduled_ends_at is null or m.scheduled_ends_at>now())))
    and (n.type<>'SCANNER_SIGNAL' or (public.has_active_membership(p.id) and exists(
      select 1 from public.scanner_events event where event.id=n.resource_id and event.occurred_at>now()-interval '5 minutes')))
    order by j.created_at limit 50 for update of j skip locked
  ), claimed as (
    update public.push_delivery_jobs j set attempts=j.attempts+1,leased_until=now()+interval '2 minutes'
    from candidates c where j.id=c.id returning j.*
  ) select c.id,s.id,s.subscription,jsonb_build_object('id',n.id,'type',n.type,'title',n.title,'body',n.body,'actorId',n.actor_id,
    'meetingId',m.id,'roomCode',m.room_code,'userId',n.user_id)
  from claimed c join public.push_subscriptions s on s.id=c.subscription_id
  join public.notifications n on n.id=c.notification_id left join public.meetings m on m.id=n.resource_id and n.resource_type='Meeting';
$$;

create or replace function public.dispatch_scanner_tick() returns void
language plpgsql security definer set search_path=public,vault,net as $$
declare v_url text; v_secret text;
begin
  if not exists(select 1 from public.scanner_streams where id='xauusd-5m' and enabled and provider is not null) then return; end if;
  select decrypted_secret into v_url from vault.decrypted_secrets where name='galaxy_scanner_dispatch_url' limit 1;
  select decrypted_secret into v_secret from vault.decrypted_secrets where name='galaxy_scanner_dispatch_secret' limit 1;
  if v_url is null or v_secret is null then return; end if;
  perform net.http_post(url:=v_url,headers:=jsonb_build_object('Content-Type','application/json','x-galaxy-scanner-secret',v_secret),body:='{}'::jsonb,timeout_milliseconds:=100000);
end; $$;

create or replace function public.get_black_galaxy_trade(p_limit integer default 40) returns jsonb
language plpgsql stable security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_result jsonb;
begin
  select jsonb_build_object('enabled',stream.enabled,'startedAt',stream.tracking_started_at,
    'lastQuoteAt',stream.runtime->'lastQuoteAt','price',stream.runtime#>'{bar,close}',
    'ready',coalesce((stream.runtime#>>'{previous,count}')::integer,0)>=9,
    'signals',(select count(*) from public.scanner_trades),
    'wins',(select count(*) from public.scanner_trades where status='CLOSED' and outcome='WIN'),
    'losses',(select count(*) from public.scanner_trades where status='CLOSED' and outcome='SL'),
    'ignored',(select count(*) from public.scanner_trades where outcome='IGNORED'),
    'trades',coalesce((select jsonb_agg(item.payload order by item.bar_at desc) from
      (select payload,bar_at from public.scanner_trades order by bar_at desc limit greatest(1,least(coalesce(p_limit,40),100))) item),'[]'::jsonb),
    'events',coalesce((select jsonb_agg(jsonb_build_object('id',event.id,'type',event.type,'at',event.occurred_at,'tradeKey',trade.trade_key,'payload',event.payload) order by event.occurred_at desc)
      from (select * from public.scanner_events order by occurred_at desc limit 40) event join public.scanner_trades trade on trade.id=event.trade_id),'[]'::jsonb))
  into v_result from public.scanner_streams stream where id='xauusd-5m';
  return v_result;
end; $$;

revoke execute on function public.claim_scanner_tick(),public.complete_scanner_tick(uuid,text,jsonb,jsonb,jsonb,jsonb),public.checkpoint_scanner_history(uuid,jsonb),public.fail_scanner_tick(uuid,text),public.queue_scanner_signal_push(),public.dispatch_scanner_tick(),public.claim_push_delivery_jobs(),public.get_black_galaxy_trade(integer) from public,anon,authenticated;
grant execute on function public.claim_scanner_tick(),public.complete_scanner_tick(uuid,text,jsonb,jsonb,jsonb,jsonb),public.checkpoint_scanner_history(uuid,jsonb),public.fail_scanner_tick(uuid,text),public.claim_push_delivery_jobs() to service_role;
grant execute on function public.get_black_galaxy_trade(integer) to authenticated;

do $$ begin
  if exists(select 1 from pg_extension where extname='pg_cron') then
    if exists(select 1 from cron.job where jobname='galaxy-scanner-signals') then perform cron.unschedule('galaxy-scanner-signals'); end if;
    perform cron.schedule('galaxy-scanner-signals','30 seconds','select public.dispatch_scanner_tick();');
  end if;
end $$;
notify pgrst,'reload schema';
commit;

-- Scanner notification symbols.
begin;

-- Formatting only: keep trade outcomes, deduplication and recipients unchanged.
create or replace function public.complete_scanner_tick(p_lease uuid,p_provider text,p_settings jsonb,p_runtime jsonb,p_trades jsonb default '[]',p_events jsonb default '[]') returns boolean
language plpgsql security definer set search_path=public as $$
declare v_stream public.scanner_streams; v_trade jsonb; v_event jsonb; v_trade_id uuid; v_event_id uuid;
  v_payload jsonb; v_detected timestamptz; v_bar timestamptz; v_body text; v_title text;
begin
  select * into v_stream from public.scanner_streams where id='xauusd-5m' for update;
  if not found or not v_stream.enabled or v_stream.lease_id is distinct from p_lease
    or v_stream.provider is distinct from p_provider or v_stream.settings is distinct from p_settings then return false; end if;
  if jsonb_typeof(p_runtime) is distinct from 'object' or octet_length(p_runtime::text)>65536 then raise exception 'Invalid scanner state'; end if;
  if jsonb_typeof(p_trades) is distinct from 'array' or jsonb_array_length(p_trades)>2
    or jsonb_typeof(p_events) is distinct from 'array' or jsonb_array_length(p_events)>5 then raise exception 'Invalid scanner batch'; end if;
  for v_trade in select value from jsonb_array_elements(p_trades) loop
    v_detected:=(v_trade->>'detectedAt')::timestamptz; v_bar:=(v_trade->>'barAt')::timestamptz;
    if v_trade->>'symbol' is distinct from 'XAUUSD' or v_trade->>'source' is distinct from p_provider
      or coalesce(v_trade->>'side','') not in ('BUY','SELL') or coalesce(v_trade->>'status','') not in ('OPEN','CLOSED')
      or v_trade->>'key' is null or v_detected is null or v_bar is null
      or (v_trade->>'timeframeMinutes')::integer is distinct from 5
      or jsonb_typeof(v_trade->'entry') is distinct from 'number' or jsonb_typeof(v_trade->'sl') is distinct from 'number'
      or jsonb_typeof(v_trade->'tp1') is distinct from 'number' or jsonb_typeof(v_trade->'tp2') is distinct from 'number'
      or jsonb_typeof(v_trade->'tp3') is distinct from 'number' then raise exception 'Invalid scanner trade'; end if;
    insert into public.scanner_trades(stream_id,trade_key,bar_at,side,status,outcome,payload)
      values(v_stream.id,v_trade->>'key',v_bar,v_trade->>'side',v_trade->>'status',v_trade->>'outcome',v_trade)
      on conflict(trade_key) do update set status=excluded.status,outcome=excluded.outcome,payload=excluded.payload;
  end loop;
  for v_event in select value from jsonb_array_elements(p_events) loop
    v_payload:=v_event->'payload'; v_detected:=(v_event->>'occurredAt')::timestamptz;
    if coalesce(v_event->>'type','') not in ('SIGNAL','TP1','TP2','TP3','SL') or v_detected is null
      or v_detected<now()-interval '2 minutes' or v_detected>now()+interval '15 seconds' then raise exception 'Invalid scanner event'; end if;
    select id into v_trade_id from public.scanner_trades where stream_id=v_stream.id and trade_key=v_event->>'tradeKey';
    if v_trade_id is null then raise exception 'Missing scanner trade'; end if;
    insert into public.scanner_events(trade_id,type,occurred_at,payload) values(v_trade_id,v_event->>'type',v_detected,v_payload)
      on conflict(trade_id,type) do nothing returning id into v_event_id;
    if v_event_id is not null then
      v_body:='🔵 Entrada '||round((v_payload->>'entry')::numeric,3)||' | 🔴 SL '||round((v_payload->>'sl')::numeric,3)
        ||' | '||(case when coalesce((v_payload->>'hit1')::boolean,false) then '✅' else '🎯' end)||' TP1 '||round((v_payload->>'tp1')::numeric,3)
        ||' | '||(case when coalesce((v_payload->>'hit2')::boolean,false) then '✅' else '🎯' end)||' TP2 '||round((v_payload->>'tp2')::numeric,3)
        ||' | '||(case when coalesce((v_payload->>'hit3')::boolean,false) then '✅' else '🎯' end)||' TP3 '||round((v_payload->>'tp3')::numeric,3);
      v_title:=(case when v_event->>'type'='SIGNAL' then '🔵 '||(v_payload->>'side')||' · Entrada'
        when v_event->>'type'='SL' and v_payload->>'outcome'='WIN' then '🔴 SL · Salida tras TP · sin descuento'
        when v_event->>'type'='SL' then '🔴 SL · Salida'
        else '✅ '||(v_event->>'type')||' alcanzado' end)||' · XAUUSD · 5m';
      insert into public.notifications(user_id,type,title,body,resource_type,resource_id)
        select p.id,'SCANNER_SIGNAL',v_title,v_body,'ScannerEvent',v_event_id
        from public.profiles p where p.status='ACTIVE' and not p.is_guest and public.has_active_membership(p.id);
    end if;
  end loop;
  if jsonb_array_length(p_events)>0 then perform public.dispatch_pending_push(); end if;
  update public.scanner_streams set runtime=p_runtime,lease_id=null,lease_until=null,last_error=null,updated_at=now() where id=v_stream.id;
  return true;
end; $$;

notify pgrst,'reload schema';
commit;

-- Scanner latency and shared analytics.
begin;

-- Incremental, shared daily totals. Visitors never scan the full trade ledger.
create table if not exists public.scanner_daily_statistics (
  day date primary key,
  totals numeric[] not null,
  updated_at timestamptz not null default now(),
  check (array_length(totals,1)=11)
);
alter table public.scanner_daily_statistics enable row level security;
revoke all on public.scanner_daily_statistics from public,anon,authenticated;
grant all on public.scanner_daily_statistics to service_role;

-- signals,wins,losses,ignored,open,sumTP,initialSL,hit1,hit2,hit3,highestTP.
-- Distances are USD/oz, before lot size and contract size. Include observed
-- targets on open trades; effectiveness still uses closed WIN/SL only.
create or replace function public.scanner_trade_metrics(p_status text,p_outcome text,p_payload jsonb) returns numeric[]
language sql immutable set search_path=public as $$
  with distances as (select
    case when coalesce((p_payload->>'hit1')::boolean,false) then abs((p_payload->>'tp1')::numeric-(p_payload->>'entry')::numeric) else 0 end as tp1,
    case when coalesce((p_payload->>'hit2')::boolean,false) then abs((p_payload->>'tp2')::numeric-(p_payload->>'entry')::numeric) else 0 end as tp2,
    case when coalesce((p_payload->>'hit3')::boolean,false) then abs((p_payload->>'tp3')::numeric-(p_payload->>'entry')::numeric) else 0 end as tp3)
  select array[1::numeric,
    case when p_status='CLOSED' and p_outcome='WIN' then 1 else 0 end,
    case when p_status='CLOSED' and p_outcome='SL' then 1 else 0 end,
    case when p_outcome='IGNORED' then 1 else 0 end,
    case when p_status='OPEN' then 1 else 0 end,
    coalesce(tp1+tp2+tp3,0),
    case when p_status='CLOSED' and p_outcome='SL' then abs((p_payload->>'entry')::numeric-(p_payload->>'sl')::numeric) else 0 end,
    case when coalesce((p_payload->>'hit1')::boolean,false) then 1 else 0 end,
    case when coalesce((p_payload->>'hit2')::boolean,false) then 1 else 0 end,
    case when coalesce((p_payload->>'hit3')::boolean,false) then 1 else 0 end,
    coalesce(greatest(tp1,tp2,tp3),0)] from distances;
$$;

create or replace function public.sync_scanner_daily_statistics() returns trigger
language plpgsql security definer set search_path=public as $$
declare v_day date; v_totals numeric[];
begin
  if tg_op='UPDATE' and old.payload is not distinct from new.payload
    and old.status=new.status and old.outcome is not distinct from new.outcome and old.bar_at=new.bar_at then return new; end if;
  if tg_op in ('UPDATE','DELETE') then
    v_day:=(old.bar_at at time zone 'America/Bogota')::date;
    v_totals:=public.scanner_trade_metrics(old.status,old.outcome,old.payload);
    update public.scanner_daily_statistics d set totals=array(select d.totals[i]-v_totals[i] from generate_series(1,11) i),updated_at=now() where day=v_day;
  end if;
  if tg_op in ('INSERT','UPDATE') then
    v_day:=(new.bar_at at time zone 'America/Bogota')::date;
    v_totals:=public.scanner_trade_metrics(new.status,new.outcome,new.payload);
    insert into public.scanner_daily_statistics as d(day,totals) values(v_day,v_totals)
      on conflict(day) do update set totals=array(select d.totals[i]+excluded.totals[i] from generate_series(1,11) i),updated_at=now();
    return new;
  end if;
  return old;
end; $$;

-- Idempotent backfill, including already recorded TP hits; no synthetic trades.
lock table public.scanner_trades in share row exclusive mode;
insert into public.scanner_daily_statistics(day,totals)
select day,array[sum(m[1]),sum(m[2]),sum(m[3]),sum(m[4]),sum(m[5]),sum(m[6]),sum(m[7]),sum(m[8]),sum(m[9]),sum(m[10]),sum(m[11])]
from (select (bar_at at time zone 'America/Bogota')::date as day,public.scanner_trade_metrics(status,outcome,payload) as m from public.scanner_trades) t group by day
on conflict(day) do update set totals=excluded.totals,updated_at=now();
drop trigger if exists scanner_daily_statistics_update on public.scanner_trades;
create trigger scanner_daily_statistics_update after insert or update or delete on public.scanner_trades for each row execute function public.sync_scanner_daily_statistics();
create index if not exists scanner_trades_recent_idx on public.scanner_trades(bar_at desc);
create index if not exists scanner_events_recent_idx on public.scanner_events(occurred_at desc);
create index if not exists push_delivery_pending_idx on public.push_delivery_jobs(leased_until,created_at) where sent_at is null and attempts<5;

create or replace function public.get_scanner_analytics() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member();
begin
  return jsonb_build_object('timezone','America/Bogota','updatedAt',(select max(updated_at) from public.scanner_daily_statistics),
    'days',coalesce((select jsonb_agg(jsonb_build_object('day',day,'signals',totals[1],'wins',totals[2],'losses',totals[3],
      'ignored',totals[4],'open',totals[5],'gain',totals[6],'loss',totals[7],'hits',jsonb_build_array(totals[8],totals[9],totals[10]),'peakGain',totals[11]) order by day)
      from public.scanner_daily_statistics where totals[1]>0),'[]'::jsonb));
end; $$;

create or replace function public.get_black_galaxy_trade(p_limit integer default 40) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_result jsonb;
begin
  select jsonb_build_object('enabled',stream.enabled,'startedAt',stream.tracking_started_at,
    'lastQuoteAt',stream.runtime->'lastQuoteAt','price',stream.runtime#>'{bar,close}',
    'ready',coalesce((stream.runtime#>>'{previous,count}')::integer,0)>=9,
    'signals',coalesce(stats.signals,0),'wins',coalesce(stats.wins,0),'losses',coalesce(stats.losses,0),'ignored',coalesce(stats.ignored,0),
    'statisticsVersion',stats.version,
    'trades',coalesce((select jsonb_agg(item.payload order by item.bar_at desc) from
      (select payload,bar_at from public.scanner_trades order by bar_at desc limit greatest(1,least(coalesce(p_limit,40),100))) item),'[]'::jsonb),
    'events',coalesce((select jsonb_agg(jsonb_build_object('id',event.id,'type',event.type,'at',event.occurred_at,'tradeKey',trade.trade_key,'payload',event.payload) order by event.occurred_at desc)
      from (select * from public.scanner_events order by occurred_at desc limit 100) event join public.scanner_trades trade on trade.id=event.trade_id),'[]'::jsonb))
  into v_result from public.scanner_streams stream cross join
    (select sum(totals[1]) signals,sum(totals[2]) wins,sum(totals[3]) losses,sum(totals[4]) ignored,max(updated_at) version from public.scanner_daily_statistics) stats
  where stream.id='xauusd-5m';
  return v_result;
end; $$;

-- A single global sampler, independent of connected visitors. Check twice per
-- source sample to reduce phase delay; provider OHLC quota is unchanged.
create or replace function public.claim_scanner_tick() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_stream public.scanner_streams; v_lease uuid:=gen_random_uuid();
begin
  select * into v_stream from public.scanner_streams where id='xauusd-5m' and enabled and provider is not null
    and next_poll_at<=now() and coalesce(lease_until,'-infinity')<=now() for update skip locked;
  if not found then return null; end if;
  update public.scanner_streams set lease_id=v_lease,lease_until=now()+interval '90 seconds',next_poll_at=now()+interval '14 seconds' where id=v_stream.id;
  return jsonb_build_object('lease',v_lease,'provider',v_stream.provider,'settings',v_stream.settings,'runtime',v_stream.runtime);
end; $$;

-- Avoid Edge Function and provider calls while the source response is cached.
create or replace function public.dispatch_scanner_tick() returns void
language plpgsql security definer set search_path=public,vault,net as $$
declare v_url text; v_secret text;
begin
  if not exists(select 1 from public.scanner_streams where id='xauusd-5m' and enabled and provider is not null
    and next_poll_at<=now() and coalesce(lease_until,'-infinity')<=now()
    and coalesce((runtime->>'nextQuoteFetchAt')::numeric,0)<=extract(epoch from now())*1000) then return; end if;
  select decrypted_secret into v_url from vault.decrypted_secrets where name='galaxy_scanner_dispatch_url' limit 1;
  select decrypted_secret into v_secret from vault.decrypted_secrets where name='galaxy_scanner_dispatch_secret' limit 1;
  if v_url is null or v_secret is null then return; end if;
  perform net.http_post(url:=v_url,headers:=jsonb_build_object('Content-Type','application/json','x-galaxy-scanner-secret',v_secret),body:='{}'::jsonb,timeout_milliseconds:=100000);
end; $$;

-- Preserve eligibility/read/expiry rules. A scanner delivery lease covers the
-- bounded send, without imposing the old two-minute retry delay on trading.
create or replace function public.claim_push_delivery_jobs() returns table(job_id uuid,subscription_id uuid,subscription jsonb,notification jsonb)
language sql security definer set search_path=public as $$
  with candidates as (
    select j.id from public.push_delivery_jobs j
    join public.push_subscriptions s on s.id=j.subscription_id
    join public.notifications n on n.id=j.notification_id and n.user_id=s.user_id
    join public.profiles p on p.id=s.user_id
    left join public.meetings m on m.id=n.resource_id and n.resource_type='Meeting'
    where j.sent_at is null and j.attempts<5 and j.leased_until<=now()
    and n.read_at is null and n.created_at>now()-interval '24 hours' and p.status='ACTIVE' and not p.is_guest
    and (n.resource_type<>'Meeting' or (m.status='ACTIVE' and not m.locked and (m.scheduled_ends_at is null or m.scheduled_ends_at>now())))
    and (n.type<>'SCANNER_SIGNAL' or (public.has_active_membership(p.id) and exists(
      select 1 from public.scanner_events event where event.id=n.resource_id and event.occurred_at>now()-interval '5 minutes')))
    order by (n.type='SCANNER_SIGNAL') desc,j.created_at limit 50 for update of j skip locked
  ), claimed as (
    update public.push_delivery_jobs j set attempts=j.attempts+1,leased_until=now()+
      case when n.type='SCANNER_SIGNAL' then interval '20 seconds' else interval '2 minutes' end
    from candidates c,public.notifications n where j.id=c.id and n.id=j.notification_id returning j.*
  ) select c.id,s.id,s.subscription,jsonb_build_object('id',n.id,'type',n.type,'title',n.title,'body',n.body,'actorId',n.actor_id,
    'meetingId',m.id,'roomCode',m.room_code,'userId',n.user_id,'createdAt',n.created_at)
  from claimed c join public.push_subscriptions s on s.id=c.subscription_id
  join public.notifications n on n.id=c.notification_id left join public.meetings m on m.id=n.resource_id and n.resource_type='Meeting';
$$;

-- Fast retry only when trading jobs exist. The existing meeting/message cron
-- keeps its schedule and behavior; no Edge Function call for an empty queue.
create or replace function public.retry_scanner_push() returns void
language plpgsql security definer set search_path=public as $$
begin
  if exists(select 1 from public.push_delivery_jobs j join public.notifications n on n.id=j.notification_id
    where j.sent_at is null and j.attempts<5 and j.leased_until<=now() and n.type='SCANNER_SIGNAL'
    and n.read_at is null and n.created_at>now()-interval '5 minutes') then perform public.dispatch_pending_push(); end if;
end; $$;

revoke execute on function public.scanner_trade_metrics(text,text,jsonb),public.sync_scanner_daily_statistics(),public.get_scanner_analytics(),public.retry_scanner_push() from public,anon,authenticated;
grant execute on function public.get_scanner_analytics() to authenticated;
grant execute on function public.scanner_trade_metrics(text,text,jsonb) to service_role;
do $$ begin
  if exists(select 1 from pg_extension where extname='pg_cron') then
    if exists(select 1 from cron.job where jobname='galaxy-scanner-signals') then perform cron.unschedule('galaxy-scanner-signals'); end if;
    perform cron.schedule('galaxy-scanner-signals','15 seconds','select public.dispatch_scanner_tick();');
    if exists(select 1 from cron.job where jobname='galaxy-scanner-push-retry') then perform cron.unschedule('galaxy-scanner-push-retry'); end if;
    perform cron.schedule('galaxy-scanner-push-retry','15 seconds','select public.retry_scanner_push();');
  end if;
end $$;
notify pgrst,'reload schema';
commit;

-- Fixed target scenarios and purple analysis.
begin;

-- Cached, shared target scenarios. Readers never scan the raw trade ledger.
alter table public.scanner_daily_statistics add column if not exists targets jsonb not null default '[]'::jsonb;

create or replace function public.refresh_scanner_target_statistics(p_day date) returns void
language sql security definer set search_path=public as $$
  with facts as (
    select level,t.id,t.status,coalesce((t.payload->>('hit'||level))::boolean,false) as hit,
      coalesce((t.payload->>'hit1')::boolean,false) as previous_tp,
      (coalesce(t.outcome='SL',false) or exists(select 1 from public.scanner_events e where e.trade_id=t.id and e.type='SL')) as stopped,
      abs((t.payload->>('tp'||level))::numeric-(t.payload->>'entry')::numeric) as gain,
      abs((t.payload->>'sl')::numeric-(t.payload->>'entry')::numeric) as loss
    from generate_series(1,3) level left join public.scanner_trades t
      on t.bar_at>=p_day::timestamp at time zone 'America/Bogota'
      and t.bar_at<(p_day+1)::timestamp at time zone 'America/Bogota'
  ), grouped as (
    select level,count(*) filter(where hit) as wins,coalesce(sum(gain) filter(where hit),0) as gain,
      count(*) filter(where stopped and not hit) as losses,coalesce(sum(loss) filter(where stopped and not hit),0) as loss,
      count(*) filter(where stopped and not hit and previous_tp) as protected_stops,
      coalesce(sum(loss) filter(where stopped and not hit and previous_tp),0) as protected_loss,
      count(*) filter(where status='OPEN' and not hit and not stopped) as pending,
      count(*) filter(where status='CLOSED' and not hit and not stopped) as excluded
    from facts group by level
  ) update public.scanner_daily_statistics set targets=(select jsonb_agg(jsonb_build_object(
    'level',level,'wins',wins,'gain',gain,'losses',losses,'loss',loss,'protectedStops',protected_stops,
    'protectedLoss',protected_loss,'pending',pending,'excluded',excluded) order by level) from grouped),updated_at=now()
    where day=p_day;
$$;

create or replace function public.sync_scanner_target_statistics() returns trigger
language plpgsql security definer set search_path=public as $$
declare v_day date; v_old_day date; v_trade uuid;
begin
  if tg_table_name='scanner_trades' then
    if tg_op='UPDATE' and old.payload is not distinct from new.payload and old.status=new.status
      and old.outcome is not distinct from new.outcome and old.bar_at=new.bar_at then return new; end if;
    if tg_op<>'INSERT' then v_old_day:=(old.bar_at at time zone 'America/Bogota')::date; end if;
    if tg_op<>'DELETE' then v_day:=(new.bar_at at time zone 'America/Bogota')::date; end if;
    if v_old_day is not null and v_old_day is distinct from v_day then perform public.refresh_scanner_target_statistics(v_old_day); end if;
  else
    if tg_op='DELETE' then
      if old.type<>'SL' then return old; end if;
      v_trade:=old.trade_id;
    else
      if new.type<>'SL' then return new; end if;
      v_trade:=new.trade_id;
    end if;
    select (bar_at at time zone 'America/Bogota')::date into v_day from public.scanner_trades where id=v_trade;
  end if;
  if v_day is not null then perform public.refresh_scanner_target_statistics(v_day); end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end; $$;

lock table public.scanner_trades,public.scanner_events in share row exclusive mode;
-- Run after the existing daily-total trigger, so newly inserted dates exist.
drop trigger if exists zz_scanner_target_statistics on public.scanner_trades;
create trigger zz_scanner_target_statistics after insert or update or delete on public.scanner_trades
  for each row execute function public.sync_scanner_target_statistics();
drop trigger if exists scanner_stop_target_statistics on public.scanner_events;
create trigger scanner_stop_target_statistics after insert or delete on public.scanner_events
  for each row execute function public.sync_scanner_target_statistics();
do $$ declare v_day date; begin
  for v_day in select day from public.scanner_daily_statistics loop perform public.refresh_scanner_target_statistics(v_day); end loop;
end $$;

create or replace function public.get_scanner_analytics() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member();
begin
  return jsonb_build_object('timezone','America/Bogota','updatedAt',(select max(updated_at) from public.scanner_daily_statistics),
    'days',coalesce((select jsonb_agg(jsonb_build_object('day',day,'signals',totals[1],'wins',totals[2],'losses',totals[3],
      'ignored',totals[4],'open',totals[5],'gain',totals[6],'loss',totals[7],'hits',jsonb_build_array(totals[8],totals[9],totals[10]),
      'peakGain',totals[11],'targets',targets) order by day)
      from public.scanner_daily_statistics where totals[1]>0),'[]'::jsonb));
end; $$;

-- Check the expiry of the shared provider cache every five seconds. Only a
-- due, unlocked stream invokes the Edge Function; clients add no sampler load.
create or replace function public.claim_scanner_tick() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_stream public.scanner_streams; v_lease uuid:=gen_random_uuid();
begin
  select * into v_stream from public.scanner_streams where id='xauusd-5m' and enabled and provider is not null
    and next_poll_at<=now() and coalesce(lease_until,'-infinity')<=now() for update skip locked;
  if not found then return null; end if;
  update public.scanner_streams set lease_id=v_lease,lease_until=now()+interval '90 seconds',next_poll_at=now()+interval '4 seconds' where id=v_stream.id;
  return jsonb_build_object('lease',v_lease,'provider',v_stream.provider,'settings',v_stream.settings,'runtime',v_stream.runtime);
end; $$;

-- An unavailable provider must not turn the faster scheduler into a hot retry
-- loop. Keep the saved state/history and back off only on actual failures.
create or replace function public.fail_scanner_tick(p_lease uuid,p_code text) returns void
language sql security definer set search_path=public as $$
  update public.scanner_streams set lease_id=null,lease_until=null,last_error=left(p_code,80),updated_at=now(),
    next_poll_at=greatest(next_poll_at,now()+interval '30 seconds') where id='xauusd-5m' and lease_id=p_lease;
$$;

revoke execute on function public.refresh_scanner_target_statistics(date),public.sync_scanner_target_statistics() from public,anon,authenticated;
grant execute on function public.refresh_scanner_target_statistics(date) to service_role;
do $$ begin
  if exists(select 1 from pg_extension where extname='pg_cron') then
    if exists(select 1 from cron.job where jobname='galaxy-scanner-signals') then perform cron.unschedule('galaxy-scanner-signals'); end if;
    perform cron.schedule('galaxy-scanner-signals','5 seconds','select public.dispatch_scanner_tick();');
  end if;
end $$;
notify pgrst,'reload schema';
commit;

-- Notification inbox reading and storage cleanup.
begin;

-- Remove only the caller's notification envelopes and their FK-linked push
-- jobs. Trades, events, messages, invitations and membership records stay put.
create or replace function public.mark_all_notifications_read() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_user(); v_result jsonb;
begin
  with cleared as (
    delete from public.notifications n where n.user_id=v_user returning n.*
  ), recent as (
    select * from cleared order by created_at desc,id desc limit 100
  ), notices as (
    select n.*,m.id meeting_id,m.title meeting_title,m.room_code,m.status meeting_status,
      mp.id participant_id,mi.id invitation_id,mi.status invitation_status
    from recent n
    left join public.meetings m on m.id=n.resource_id and n.resource_type='Meeting'
    left join public.meeting_participants mp on n.type='MEETING_JOIN_REQUEST' and mp.meeting_id=n.resource_id and mp.user_id=n.actor_id
    left join public.meeting_invitations mi on n.type='MEETING_INVITE' and mi.meeting_id=n.resource_id and mi.invitee_id=n.user_id
  ) select jsonb_build_object('updated',(select count(*) from cleared where read_at is null),
    'cleared',(select count(*) from cleared),'readAt',now(),
    'clearedScannerIds',coalesce((select jsonb_agg(id) from cleared where type='SCANNER_SIGNAL' and created_at>now()-interval '5 minutes'),'[]'::jsonb),
    'notifications',coalesce((select jsonb_agg(jsonb_build_object(
      'id',n.id,'userId',n.user_id,'type',n.type,'title',n.title,'body',n.body,'resourceId',n.resource_id,'actorId',n.actor_id,
      'readAt',coalesce(n.read_at,now()),'createdAt',n.created_at,'meetingId',n.meeting_id,'meetingTitle',n.meeting_title,
      'roomCode',n.room_code,'meetingStatus',n.meeting_status,'participantId',n.participant_id,
      'invitationId',n.invitation_id,'invitationStatus',n.invitation_status) order by n.created_at desc,n.id desc) from notices n),'[]'::jsonb)) into v_result;
  return v_result;
end; $$;

revoke execute on function public.mark_all_notifications_read() from public,anon;
grant execute on function public.mark_all_notifications_read() to authenticated;
notify pgrst,'reload schema';
commit;

-- Telegram signal delivery and scheduled reports.
begin;

-- Private, opt-in delivery. Installing this migration sends nothing and does
-- not replay historical events. Bot credentials live only in server secrets.
create table if not exists public.scanner_telegram_settings (
  id boolean primary key default true check(id),
  enabled boolean not null default false,
  activated_at timestamptz,
  next_send_at timestamptz not null default '-infinity',
  dispatch_until timestamptz not null default '-infinity'
);
insert into public.scanner_telegram_settings(id) values(true) on conflict do nothing;
create table if not exists public.scanner_telegram_jobs (
  id bigint generated by default as identity primary key,
  dedupe_key text not null unique,
  kind text not null check(kind in ('EVENT','WEEKLY','MONTHLY')),
  payload jsonb not null,
  state text not null default 'pending' check(state in ('pending','sent','failed','expired')),
  attempts integer not null default 0,
  next_attempt_at timestamptz not null default now(),
  leased_until timestamptz not null default '-infinity',
  lease_token uuid,
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  telegram_message_id bigint,
  last_code text
);
create index if not exists scanner_telegram_pending_idx on public.scanner_telegram_jobs(next_attempt_at,id) where state='pending';
alter table public.scanner_telegram_settings enable row level security;
alter table public.scanner_telegram_jobs enable row level security;
revoke all on public.scanner_telegram_settings,public.scanner_telegram_jobs from public,anon,authenticated;
grant all on public.scanner_telegram_settings,public.scanner_telegram_jobs to service_role;
grant usage,select on sequence public.scanner_telegram_jobs_id_seq to service_role;

create or replace function public.dispatch_scanner_telegram() returns void
language plpgsql security definer set search_path=public,vault,net as $$
declare v_url text; v_secret text;
begin
  if not exists(select 1 from public.scanner_telegram_jobs where state='pending' and attempts<8 and expires_at>now() and next_attempt_at<=now() and leased_until<=now()) then return; end if;
  update public.scanner_telegram_settings set dispatch_until=now()+interval '25 seconds'
    where id and enabled and dispatch_until<=now();
  if not found then return; end if;
  select decrypted_secret into v_url from vault.decrypted_secrets where name='galaxy_telegram_dispatch_url' limit 1;
  select decrypted_secret into v_secret from vault.decrypted_secrets where name='galaxy_telegram_dispatch_secret' limit 1;
  if v_url is null or v_secret is null then return; end if;
  perform net.http_post(url:=v_url,headers:=jsonb_build_object('Content-Type','application/json','x-galaxy-telegram-secret',v_secret),body:='{}'::jsonb,timeout_milliseconds:=30000);
exception when others then
  -- Telegram/pg_net availability must never roll back a live scanner result.
  return;
end; $$;

create or replace function public.enqueue_scanner_telegram_event() returns trigger
language plpgsql security definer set search_path=public as $$
begin
  if not exists(select 1 from public.scanner_telegram_settings where id and enabled and new.occurred_at>=activated_at) then return new; end if;
  insert into public.scanner_telegram_jobs(dedupe_key,kind,payload,expires_at)
    values('event:'||new.id,'EVENT',jsonb_build_object('id',new.id,'tradeId',new.trade_id,'type',new.type,'occurredAt',new.occurred_at,'trade',new.payload),now()+interval '5 minutes')
    on conflict(dedupe_key) do nothing;
  perform public.dispatch_scanner_telegram();
  return new;
end; $$;
drop trigger if exists scanner_telegram_event_insert on public.scanner_events;
create trigger scanner_telegram_event_insert after insert on public.scanner_events for each row execute function public.enqueue_scanner_telegram_event();

create or replace function public.claim_scanner_telegram_job() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_settings public.scanner_telegram_settings; v_job public.scanner_telegram_jobs; v_lease uuid:=gen_random_uuid();
begin
  select * into v_settings from public.scanner_telegram_settings where id and enabled for update skip locked;
  if not found then return null; end if;
  update public.scanner_telegram_jobs set state='expired',lease_token=null where state='pending' and expires_at<=now() and leased_until<=now();
  select * into v_job from public.scanner_telegram_jobs where state='pending' and attempts<8 and expires_at>now() and next_attempt_at<=now() and leased_until<=now() order by id limit 1 for update skip locked;
  if not found then return null; end if;
  if v_settings.next_send_at>now() then return jsonb_build_object('waitMs',ceil(extract(epoch from (v_settings.next_send_at-now()))*1000)); end if;
  update public.scanner_telegram_settings set next_send_at=now()+interval '3.1 seconds' where id;
  update public.scanner_telegram_jobs set attempts=attempts+1,leased_until=now()+interval '60 seconds',lease_token=v_lease where id=v_job.id;
  return jsonb_build_object('job',jsonb_build_object('id',v_job.id,'lease',v_lease,'kind',v_job.kind,'payload',v_job.payload));
end; $$;

create or replace function public.finish_scanner_telegram_job(p_id bigint,p_lease uuid,p_status text,p_message_id bigint default null,p_retry_after integer default 0,p_code text default null) returns boolean
language plpgsql security definer set search_path=public as $$
declare v_attempts integer; v_delay integer;
begin
  if p_status not in ('sent','retry','failed') then raise exception 'Invalid delivery status'; end if;
  select attempts into v_attempts from public.scanner_telegram_jobs where id=p_id and lease_token=p_lease and state='pending' for update;
  if not found then return false; end if;
  v_delay:=least(86400,greatest(15*power(2,least(v_attempts-1,7))::integer,coalesce(p_retry_after,0)));
  update public.scanner_telegram_jobs set state=case when p_status='retry' and attempts<8 then 'pending' when p_status='retry' then 'failed' else p_status end,
    next_attempt_at=now()+make_interval(secs=>v_delay),leased_until='-infinity',lease_token=null,
    sent_at=case when p_status='sent' then now() end,telegram_message_id=p_message_id,last_code=left(p_code,32) where id=p_id;
  if p_retry_after>0 then update public.scanner_telegram_settings set next_send_at=greatest(next_send_at,now()+make_interval(secs=>least(p_retry_after,86400))) where id; end if;
  return true;
end; $$;

create or replace function public.scanner_telegram_report(p_from date,p_to date) returns jsonb
language sql stable security definer set search_path=public as $$
  with days as (select * from public.scanner_daily_statistics where day between p_from and p_to and totals[1]>0),
  ranked as (select day,totals[2] wins,totals[3] losses,totals[2]*100/(totals[2]+totals[3]) rate from days where totals[2]+totals[3]>0),
  targets as (select level,coalesce(sum((targets->level->>'gain')::numeric),0) gain,
    coalesce(sum((targets->level->>'loss')::numeric-coalesce((targets->level->>'protectedLoss')::numeric,0)),0) loss
    from generate_series(0,2) level left join days on true group by level)
  select jsonb_build_object('from',p_from,'to',p_to,'asOf',now(),'timezone','America/Bogota',
    'signals',coalesce(sum(totals[1]),0),'wins',coalesce(sum(totals[2]),0),'losses',coalesce(sum(totals[3]),0),
    'ignored',coalesce(sum(totals[4]),0),'open',coalesce(sum(totals[5]),0),'signalDays',count(*),
    'hits',jsonb_build_array(coalesce(sum(totals[8]),0),coalesce(sum(totals[9]),0),coalesce(sum(totals[10]),0)),
    'bestDay',(select jsonb_build_object('day',day,'wins',wins,'losses',losses,'rate',rate) from ranked order by rate desc,wins+losses desc,day limit 1),
    'worstDay',(select jsonb_build_object('day',day,'wins',wins,'losses',losses,'rate',rate) from ranked order by rate,wins+losses desc,day limit 1),
    'targets',(select jsonb_agg(jsonb_build_object('level',level+1,'net',(gain-loss)*10) order by level) from targets)) from days;
$$;

create or replace function public.enqueue_scanner_telegram_reports(p_now timestamptz default now()) returns void
language plpgsql security definer set search_path=public as $$
declare v_active timestamptz; v_local timestamp:=p_now at time zone 'America/Bogota'; v_start date; v_due timestamptz; v_kind text; v_key text;
begin
  select activated_at into v_active from public.scanner_telegram_settings where id and enabled;
  if not found or v_active is null then return; end if;
  update public.scanner_telegram_jobs set state=case when expires_at<=now() then 'expired' else 'failed' end,lease_token=null
    where state='pending' and leased_until<=now() and (expires_at<=now() or attempts>=8);
  foreach v_kind in array array['WEEKLY','MONTHLY'] loop
    v_start:=date_trunc(case when v_kind='WEEKLY' then 'week' else 'month' end,v_local)::date;
    v_due:=(v_start::timestamp+interval '8 hours') at time zone 'America/Bogota';
    if p_now<v_due or v_due<v_active then continue; end if;
    v_key:=lower(v_kind)||':'||v_start;
    if exists(select 1 from public.scanner_telegram_jobs where dedupe_key=v_key) then continue; end if;
    insert into public.scanner_telegram_jobs(dedupe_key,kind,payload,expires_at)
      values(v_key,v_kind,public.scanner_telegram_report((v_start-case when v_kind='WEEKLY' then interval '7 days' else interval '1 month' end)::date,v_start-1),p_now+interval '2 days')
      on conflict(dedupe_key) do nothing;
  end loop;
  -- Bounded delivery metadata retention; never touch the scanner's ledger.
  delete from public.scanner_telegram_jobs where (state='sent' and sent_at<now()-interval '45 days') or (state in ('failed','expired') and created_at<now()-interval '45 days');
  perform public.dispatch_scanner_telegram();
end; $$;

revoke execute on function public.dispatch_scanner_telegram(),public.enqueue_scanner_telegram_event(),public.claim_scanner_telegram_job(),public.finish_scanner_telegram_job(bigint,uuid,text,bigint,integer,text),public.scanner_telegram_report(date,date),public.enqueue_scanner_telegram_reports(timestamptz) from public,anon,authenticated;
grant execute on function public.dispatch_scanner_telegram(),public.claim_scanner_telegram_job(),public.finish_scanner_telegram_job(bigint,uuid,text,bigint,integer,text),public.scanner_telegram_report(date,date),public.enqueue_scanner_telegram_reports(timestamptz) to service_role;
do $$ begin
  if exists(select 1 from pg_extension where extname='pg_cron') then
    if exists(select 1 from cron.job where jobname='galaxy-scanner-telegram') then perform cron.unschedule('galaxy-scanner-telegram'); end if;
    if exists(select 1 from cron.job where jobname='galaxy-scanner-telegram-reports') then perform cron.unschedule('galaxy-scanner-telegram-reports'); end if;
    perform cron.schedule('galaxy-scanner-telegram','10 seconds','select public.dispatch_scanner_telegram();');
    perform cron.schedule('galaxy-scanner-telegram-reports','0 * * * *','select public.enqueue_scanner_telegram_reports();');
  end if;
end $$;
notify pgrst,'reload schema';
commit;

-- Private Telegram registration and community access.
begin;
create table if not exists public.telegram_community_config (
  id boolean primary key default true check(id), enabled boolean not null default false,
  chat_id bigint, bot_username text not null default 'PowereliteBot', started_at timestamptz
);
insert into public.telegram_community_config(id) values(true) on conflict do nothing;
create table if not exists public.telegram_memberships (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  telegram_id bigint unique check(telegram_id>0), username text, first_name text,
  token_hash text unique, start_token text, token_expires_at timestamptz, confirmed_at timestamptz,
  joined_at timestamptz, member_state text check(member_state in ('MEMBER','LEFT')),
  invite_link text, invite_expires_at timestamptz, invite_lease uuid, invite_lease_until timestamptz
);
create table if not exists public.telegram_webhook_updates (
  update_id bigint primary key, lease uuid not null, leased_until timestamptz not null,
  completed_at timestamptz, created_at timestamptz not null default now()
);
alter table public.telegram_community_config enable row level security;
alter table public.telegram_memberships enable row level security;
alter table public.telegram_webhook_updates enable row level security;
revoke all on public.telegram_community_config,public.telegram_memberships,public.telegram_webhook_updates from public,anon,authenticated;
grant all on public.telegram_community_config,public.telegram_memberships,public.telegram_webhook_updates to service_role;
alter table public.scanner_telegram_jobs drop constraint if exists scanner_telegram_jobs_kind_check;
alter table public.scanner_telegram_jobs add constraint scanner_telegram_jobs_kind_check check(kind in ('EVENT','WEEKLY','MONTHLY','WELCOME','LINK','LINK_ERROR','PHOTO'));
alter table public.scanner_telegram_jobs add column if not exists recipient_id bigint;

create or replace function public.telegram_user_eligible(p_user uuid) returns boolean
language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.profiles where id=p_user and status='ACTIVE' and not is_guest and public.has_active_membership(id));
$$;
create or replace function public.telegram_access_view(p_row public.telegram_memberships) returns jsonb
language sql stable security definer set search_path=public as $$
  select jsonb_build_object('enabled',coalesce((select enabled from public.telegram_community_config where id),false),
    'state',case when p_row.confirmed_at is not null then case when p_row.member_state='MEMBER' then 'JOINED' else 'LINKED' end
      when p_row.token_expires_at>now() and p_row.telegram_id is not null then 'PROPOSED'
      when p_row.token_expires_at>now() then 'WAITING' else 'UNLINKED' end,
    'username',p_row.username,'firstName',p_row.first_name,
    'inviteUrl',case when p_row.confirmed_at is not null and p_row.invite_expires_at>now() then p_row.invite_link end,
    'expiresAt',p_row.invite_expires_at);
$$;
create or replace function public.get_telegram_access() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_row public.telegram_memberships;
begin
  select * into v_row from public.telegram_memberships where user_id=v_user;
  return public.telegram_access_view(v_row);
end; $$;
create or replace function public.begin_telegram_access() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_row public.telegram_memberships; v_token text:=replace(gen_random_uuid()::text,'-',''); v_bot text;
begin
  select bot_username into v_bot from public.telegram_community_config where id and enabled;
  if not found then raise exception 'El acceso a Telegram todavía no está disponible.'; end if;
  insert into public.telegram_memberships(user_id) values(v_user) on conflict do nothing;
  select * into v_row from public.telegram_memberships where user_id=v_user for update;
  if v_row.confirmed_at is not null or (v_row.telegram_id is not null and v_row.token_expires_at>now()) then return public.telegram_access_view(v_row); end if;
  if v_row.token_expires_at>now() and v_row.start_token is not null then return public.telegram_access_view(v_row)||jsonb_build_object('botUrl','https://t.me/'||v_bot||'?start=galaxy_'||v_row.start_token); end if;
  update public.telegram_memberships set telegram_id=null,username=null,first_name=null,
    start_token=v_token,token_hash=encode(sha256(convert_to(v_token,'UTF8')),'hex'),token_expires_at=now()+interval '15 minutes' where user_id=v_user returning * into v_row;
  return public.telegram_access_view(v_row)||jsonb_build_object('botUrl','https://t.me/'||v_bot||'?start=galaxy_'||v_token);
end; $$;
create or replace function public.confirm_telegram_access() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_row public.telegram_memberships;
begin
  select * into v_row from public.telegram_memberships where user_id=v_user for update;
  if v_row.confirmed_at is null then
    if v_row.telegram_id is null or coalesce(v_row.token_expires_at,'-infinity')<=now() then raise exception 'Abre el bot desde Galaxy antes de confirmar tu cuenta.'; end if;
    update public.telegram_memberships set confirmed_at=now(),token_hash=null,start_token=null where user_id=v_user returning * into v_row;
  end if;
  return public.telegram_access_view(v_row);
end; $$;
create or replace function public.reset_telegram_proposal() returns void
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member();
begin
  update public.telegram_memberships set telegram_id=null,username=null,first_name=null,token_hash=null,start_token=null,token_expires_at=null where user_id=v_user and confirmed_at is null;
end; $$;

create or replace function public.propose_telegram_account(p_token text,p_telegram_id bigint,p_username text,p_first_name text) returns boolean
language plpgsql security definer set search_path=public as $$
declare v_row public.telegram_memberships;
begin
  if p_token !~ '^[a-f0-9]{32}$' or p_telegram_id<=0 or not exists(select 1 from public.telegram_community_config where id and enabled) then return false; end if;
  select * into v_row from public.telegram_memberships where token_hash=encode(sha256(convert_to(p_token,'UTF8')),'hex') and token_expires_at>now() and confirmed_at is null for update;
  if not found or not public.telegram_user_eligible(v_row.user_id) or (v_row.telegram_id is not null and v_row.telegram_id<>p_telegram_id) then return false; end if;
  update public.telegram_memberships set telegram_id=p_telegram_id,username=left(p_username,64),first_name=left(p_first_name,80) where user_id=v_row.user_id;
  insert into public.scanner_telegram_jobs(dedupe_key,kind,payload,recipient_id,expires_at)
    values('link:'||v_row.token_hash,'LINK','{}',p_telegram_id,now()+interval '15 minutes') on conflict do nothing;
  perform public.dispatch_scanner_telegram(); return true;
exception when unique_violation then return false;
end; $$;
create or replace function public.claim_telegram_invite(p_user uuid) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.telegram_memberships; v_chat bigint; v_lease uuid:=gen_random_uuid();
begin
  select chat_id into v_chat from public.telegram_community_config where id and enabled;
  if v_chat is null or not public.telegram_user_eligible(p_user) then raise exception 'Acceso no disponible.'; end if;
  select * into v_row from public.telegram_memberships where user_id=p_user and confirmed_at is not null for update;
  if not found then raise exception 'Confirma primero tu cuenta de Telegram.'; end if;
  if v_row.invite_expires_at>now()+interval '30 seconds' then return jsonb_build_object('inviteUrl',v_row.invite_link,'expiresAt',v_row.invite_expires_at); end if;
  if v_row.invite_lease_until>now() then return jsonb_build_object('busy',true); end if;
  update public.telegram_memberships set invite_lease=v_lease,invite_lease_until=now()+interval '60 seconds' where user_id=p_user;
  return jsonb_build_object('lease',v_lease,'chatId',v_chat,'telegramId',v_row.telegram_id);
end; $$;
create or replace function public.complete_telegram_invite(p_user uuid,p_lease uuid,p_link text,p_expires timestamptz) returns boolean
language plpgsql security definer set search_path=public as $$
begin
  if p_link !~ '^https://t[.]me/[+][A-Za-z0-9_-]+$' or p_expires<=now() or p_expires>now()+interval '15 minutes' then raise exception 'Invitación inválida.'; end if;
  update public.telegram_memberships set invite_link=p_link,invite_expires_at=p_expires,invite_lease=null,invite_lease_until=null
    where user_id=p_user and invite_lease=p_lease and invite_lease_until>now(); return found;
end; $$;
create or replace function public.authorize_telegram_member(p_telegram_id bigint,p_link text default null) returns boolean
language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.telegram_memberships where telegram_id=p_telegram_id and confirmed_at is not null and public.telegram_user_eligible(user_id)
    and (p_link is null or (invite_link=p_link and invite_expires_at>now())));
$$;
create or replace function public.mark_telegram_member(p_telegram_id bigint,p_state text) returns void
language plpgsql security definer set search_path=public as $$
declare v_row public.telegram_memberships;
begin
  if p_state not in ('MEMBER','LEFT') then raise exception 'Estado inválido'; end if;
  select * into v_row from public.telegram_memberships where telegram_id=p_telegram_id and confirmed_at is not null for update;
  if not found then return; end if;
  if p_state='MEMBER' and not public.telegram_user_eligible(v_row.user_id) then return; end if;
  update public.telegram_memberships set member_state=p_state,joined_at=case when p_state='MEMBER' then coalesce(joined_at,now()) else joined_at end,
    invite_link=case when p_state='LEFT' then null else invite_link end,invite_expires_at=case when p_state='LEFT' then null else invite_expires_at end where user_id=v_row.user_id;
  if p_state='MEMBER' then
    insert into public.scanner_telegram_jobs(dedupe_key,kind,payload,expires_at)
      values('welcome:'||p_telegram_id,'WELCOME','{}',now()+interval '1 day') on conflict do nothing;
    perform public.dispatch_scanner_telegram();
  end if;
end; $$;

create or replace function public.claim_telegram_webhook_update(p_update bigint) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_lease uuid:=gen_random_uuid(); v_row public.telegram_webhook_updates;
begin
  insert into public.telegram_webhook_updates(update_id,lease,leased_until) values(p_update,v_lease,now()+interval '60 seconds') on conflict do nothing;
  select * into v_row from public.telegram_webhook_updates where update_id=p_update for update;
  if v_row.completed_at is not null then return jsonb_build_object('done',true); end if;
  if v_row.lease<>v_lease and v_row.leased_until>now() then return jsonb_build_object('busy',true); end if;
  update public.telegram_webhook_updates set lease=v_lease,leased_until=now()+interval '60 seconds' where update_id=p_update;
  return jsonb_build_object('lease',v_lease);
end; $$;
create or replace function public.complete_telegram_webhook_update(p_update bigint,p_lease uuid) returns boolean
language plpgsql security definer set search_path=public as $$
begin
  update public.telegram_webhook_updates set completed_at=now() where update_id=p_update and lease=p_lease; return found;
end; $$;

-- Reuse the delivery queue. Trading events retain priority during join bursts.
create or replace function public.claim_scanner_telegram_job() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_settings public.scanner_telegram_settings; v_job public.scanner_telegram_jobs; v_lease uuid:=gen_random_uuid(); v_chat bigint;
begin
  select * into v_settings from public.scanner_telegram_settings where id and enabled for update skip locked;
  if not found then return null; end if;
  update public.scanner_telegram_jobs set state='expired',lease_token=null where state='pending' and expires_at<=now() and leased_until<=now();
  select * into v_job from public.scanner_telegram_jobs where state='pending' and attempts<8 and expires_at>now() and next_attempt_at<=now() and leased_until<=now()
    order by case kind when 'EVENT' then 0 when 'WEEKLY' then 1 when 'MONTHLY' then 1 when 'LINK' then 2 else 3 end,id limit 1 for update skip locked;
  if not found then return null; end if;
  if v_settings.next_send_at>now() then return jsonb_build_object('waitMs',ceil(extract(epoch from (v_settings.next_send_at-now()))*1000)); end if;
  select chat_id into v_chat from public.telegram_community_config where id;
  update public.scanner_telegram_settings set next_send_at=now()+interval '3.1 seconds' where id;
  update public.scanner_telegram_jobs set attempts=attempts+1,leased_until=now()+interval '60 seconds',lease_token=v_lease where id=v_job.id;
  return jsonb_build_object('job',jsonb_build_object('id',v_job.id,'lease',v_lease,'kind',v_job.kind,'payload',v_job.payload,'chatId',coalesce(v_job.recipient_id,v_chat)));
end; $$;
create or replace function public.maintain_telegram_memberships() returns void
language plpgsql security definer set search_path=public as $$
begin
  delete from public.telegram_webhook_updates where created_at<now()-interval '7 days' and (completed_at is not null or leased_until<now());
  delete from public.telegram_memberships where confirmed_at is null and token_expires_at<now()-interval '1 day';
end; $$;

revoke execute on function public.telegram_user_eligible(uuid),public.telegram_access_view(public.telegram_memberships),public.get_telegram_access(),public.begin_telegram_access(),public.confirm_telegram_access(),public.reset_telegram_proposal(),public.propose_telegram_account(text,bigint,text,text),public.claim_telegram_invite(uuid),public.complete_telegram_invite(uuid,uuid,text,timestamptz),public.authorize_telegram_member(bigint,text),public.mark_telegram_member(bigint,text),public.claim_telegram_webhook_update(bigint),public.complete_telegram_webhook_update(bigint,uuid),public.maintain_telegram_memberships() from public,anon,authenticated;
grant execute on function public.get_telegram_access(),public.begin_telegram_access(),public.confirm_telegram_access(),public.reset_telegram_proposal() to authenticated;
grant execute on function public.propose_telegram_account(text,bigint,text,text),public.claim_telegram_invite(uuid),public.complete_telegram_invite(uuid,uuid,text,timestamptz),public.authorize_telegram_member(bigint,text),public.mark_telegram_member(bigint,text),public.claim_telegram_webhook_update(bigint),public.complete_telegram_webhook_update(bigint,uuid),public.maintain_telegram_memberships() to service_role;
do $$ begin
  if exists(select 1 from pg_extension where extname='pg_cron') then
    if exists(select 1 from cron.job where jobname='galaxy-telegram-memberships') then perform cron.unschedule('galaxy-telegram-memberships'); end if;
    perform cron.schedule('galaxy-telegram-memberships','17 * * * *','select public.maintain_telegram_memberships();');
  end if;
end $$;
notify pgrst,'reload schema';
commit;

-- Telegram return routing and resumable proposals.
begin;
alter table public.telegram_memberships add column if not exists link_issue text;
alter table public.scanner_telegram_jobs drop constraint if exists scanner_telegram_jobs_kind_check;
alter table public.scanner_telegram_jobs add constraint scanner_telegram_jobs_kind_check check(kind in ('EVENT','WEEKLY','MONTHLY','WELCOME','LINK','LINK_ERROR','PHOTO'));

create or replace function public.telegram_access_view(p_row public.telegram_memberships) returns jsonb
language sql stable security definer set search_path=public as $$
  select jsonb_build_object('enabled',coalesce((select enabled from public.telegram_community_config where id),false),
    'state',case when p_row.confirmed_at is not null then case when p_row.member_state='MEMBER' then 'JOINED' else 'LINKED' end
      when p_row.token_expires_at>now() and p_row.telegram_id is not null then 'PROPOSED'
      when p_row.token_expires_at>now() then 'WAITING' else 'UNLINKED' end,
    'username',p_row.username,'firstName',p_row.first_name,'linkIssue',case when p_row.confirmed_at is null then p_row.link_issue end,
    'inviteUrl',case when p_row.confirmed_at is not null and p_row.invite_expires_at>now() then p_row.invite_link end,
    'expiresAt',p_row.invite_expires_at);
$$;

create or replace function public.begin_telegram_access() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_row public.telegram_memberships; v_token text:=replace(gen_random_uuid()::text,'-',''); v_bot text;
begin
  select bot_username into v_bot from public.telegram_community_config where id and enabled;
  if not found then raise exception 'El acceso a Telegram todavía no está disponible.'; end if;
  insert into public.telegram_memberships(user_id) values(v_user) on conflict do nothing;
  select * into v_row from public.telegram_memberships where user_id=v_user for update;
  if v_row.confirmed_at is not null or (v_row.telegram_id is not null and v_row.token_expires_at>now()) then return public.telegram_access_view(v_row); end if;
  if v_row.token_expires_at>now() and v_row.start_token is not null then return public.telegram_access_view(v_row)||jsonb_build_object('botUrl','https://t.me/'||v_bot||'?start=galaxy_'||v_row.start_token); end if;
  update public.telegram_memberships set telegram_id=null,username=null,first_name=null,link_issue=null,
    start_token=v_token,token_hash=encode(sha256(convert_to(v_token,'UTF8')),'hex'),token_expires_at=now()+interval '15 minutes' where user_id=v_user returning * into v_row;
  return public.telegram_access_view(v_row)||jsonb_build_object('botUrl','https://t.me/'||v_bot||'?start=galaxy_'||v_token);
end; $$;
create or replace function public.reset_telegram_proposal() returns void
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member();
begin
  update public.telegram_memberships set telegram_id=null,username=null,first_name=null,token_hash=null,start_token=null,token_expires_at=null,link_issue=null where user_id=v_user and confirmed_at is null;
end; $$;

create or replace function public.propose_telegram_account_v2(p_token text,p_telegram_id bigint,p_username text,p_first_name text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.telegram_memberships; v_previous public.telegram_memberships; v_issue text;
begin
  if p_token is null or p_token !~ '^[a-f0-9]{32}$' or p_telegram_id is null or p_telegram_id<=0
    or not exists(select 1 from public.telegram_community_config where id and enabled) then return jsonb_build_object('accepted',false,'reason','INVALID_LINK'); end if;
  -- Serialize proposals from one Telegram identity, including cross-account starts.
  perform pg_advisory_xact_lock(hashtextextended('galaxy:telegram:'||p_telegram_id,0));
  select * into v_row from public.telegram_memberships where token_hash=encode(sha256(convert_to(p_token,'UTF8')),'hex') and token_expires_at>now() and confirmed_at is null for update;
  if not found then return jsonb_build_object('accepted',false,'reason','INVALID_LINK'); end if;
  if not public.telegram_user_eligible(v_row.user_id) then return jsonb_build_object('accepted',false,'reason','ACCESS_UNAVAILABLE'); end if;
  if v_row.telegram_id is not null and v_row.telegram_id<>p_telegram_id then v_issue:='DIFFERENT_TELEGRAM'; end if;
  select * into v_previous from public.telegram_memberships where telegram_id=p_telegram_id and user_id<>v_row.user_id for update;
  if found and v_previous.confirmed_at is not null then v_issue:='ALREADY_LINKED'; end if;
  if v_issue is not null then
    update public.telegram_memberships set link_issue=v_issue where user_id=v_row.user_id;
    insert into public.scanner_telegram_jobs(dedupe_key,kind,payload,recipient_id,expires_at)
      values('link-error:'||v_row.token_hash||':'||v_issue,'LINK_ERROR',jsonb_build_object('reason',v_issue),p_telegram_id,now()+interval '15 minutes') on conflict do nothing;
    perform public.dispatch_scanner_telegram(); return jsonb_build_object('accepted',false,'reason',v_issue);
  end if;
  -- A new /start from the Telegram owner can move an UNCONFIRMED proposal.
  -- Confirmed bindings are immutable here and still require their original Galaxy account.
  if v_previous.user_id is not null then
    update public.telegram_memberships set telegram_id=null,username=null,first_name=null,link_issue='REOPENED_ELSEWHERE'
      where user_id=v_previous.user_id and confirmed_at is null;
  end if;
  update public.telegram_memberships set telegram_id=p_telegram_id,username=left(p_username,64),first_name=left(p_first_name,80),link_issue=null where user_id=v_row.user_id;
  insert into public.scanner_telegram_jobs(dedupe_key,kind,payload,recipient_id,expires_at)
    values('link:'||v_row.token_hash,'LINK','{}',p_telegram_id,now()+interval '15 minutes') on conflict do nothing;
  perform public.dispatch_scanner_telegram(); return jsonb_build_object('accepted',true);
end; $$;

-- Preserve the old RPC signature for in-flight updates and existing integrations.
create or replace function public.propose_telegram_account(p_token text,p_telegram_id bigint,p_username text,p_first_name text) returns boolean
language sql security definer set search_path=public as $$
  select (public.propose_telegram_account_v2(p_token,p_telegram_id,p_username,p_first_name)->>'accepted')::boolean;
$$;
revoke execute on function public.propose_telegram_account_v2(text,bigint,text,text) from public,anon,authenticated;
grant execute on function public.propose_telegram_account_v2(text,bigint,text,text) to service_role;
notify pgrst,'reload schema';
commit;

-- Private scheduled Telegram photos using the existing dispatcher.
begin;
alter table public.scanner_telegram_jobs drop constraint if exists scanner_telegram_jobs_kind_check;
alter table public.scanner_telegram_jobs add constraint scanner_telegram_jobs_kind_check check(kind in ('EVENT','WEEKLY','MONTHLY','WELCOME','LINK','LINK_ERROR','PHOTO'));
-- PHOTO uses the existing next_attempt_at timestamp and private ten-second
-- dispatcher. No extra polling loop, cron job or automatic historical replay.
create or replace function public.claim_scanner_telegram_job() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_settings public.scanner_telegram_settings; v_job public.scanner_telegram_jobs; v_lease uuid:=gen_random_uuid(); v_chat bigint;
begin
  select * into v_settings from public.scanner_telegram_settings where id and enabled for update skip locked;
  if not found then return null; end if;
  update public.scanner_telegram_jobs set state='expired',lease_token=null where state='pending' and expires_at<=now() and leased_until<=now();
  select * into v_job from public.scanner_telegram_jobs where state='pending' and attempts<8 and expires_at>now() and next_attempt_at<=now() and leased_until<=now()
    order by case kind when 'EVENT' then 0 when 'WEEKLY' then 1 when 'MONTHLY' then 1 when 'PHOTO' then 1 when 'LINK' then 2 else 3 end,id limit 1 for update skip locked;
  if not found then return null; end if;
  if v_settings.next_send_at>now() then return jsonb_build_object('waitMs',ceil(extract(epoch from (v_settings.next_send_at-now()))*1000)); end if;
  select chat_id into v_chat from public.telegram_community_config where id;
  update public.scanner_telegram_settings set next_send_at=now()+interval '3.1 seconds' where id;
  update public.scanner_telegram_jobs set attempts=attempts+1,leased_until=now()+interval '60 seconds',lease_token=v_lease where id=v_job.id;
  return jsonb_build_object('job',jsonb_build_object('id',v_job.id,'lease',v_lease,'kind',v_job.kind,'payload',v_job.payload,'chatId',coalesce(v_job.recipient_id,v_chat)));
end; $$;
notify pgrst,'reload schema';
commit;

-- Independent Galaxy Aurum Bot M5 strategy and Telegram image reports.
begin;
-- Deliberately independent: the existing scanner, its ledger and daily totals
-- retain their original rules. Both engines consume the same provider sample.
create table if not exists public.range_scanner_state (
 id boolean primary key default true check(id), enabled boolean not null default false,
 runtime jsonb not null default '{}',lease uuid,lease_until timestamptz,started_at timestamptz,
 updated_at timestamptz not null default now(),last_error text
);
alter table public.range_scanner_state add column if not exists totals numeric[] not null default array[0,0,0,0,0,0,0,0,0]::numeric[];
alter table public.range_scanner_state add column if not exists statistics_version timestamptz not null default now();
insert into public.range_scanner_state(id) values(true) on conflict do nothing;
create table if not exists public.range_scanner_trades (
 id uuid primary key default gen_random_uuid(),trade_key text unique not null,bar_at timestamptz not null unique,
 status text not null check(status in ('OPEN','CLOSED')),outcome text check(outcome in ('WIN','SL','BE')),
 payload jsonb not null
);
create unique index if not exists range_one_open_idx on public.range_scanner_trades(status) where status='OPEN';
create index if not exists range_recent_idx on public.range_scanner_trades(bar_at desc);
create table if not exists public.range_scanner_events (
 id uuid primary key default gen_random_uuid(),trade_id uuid not null references public.range_scanner_trades(id),
 type text not null check(type in ('SIGNAL','BE','CLOSED')),occurred_at timestamptz not null,payload jsonb not null,unique(trade_id,type)
);
create index if not exists range_events_recent_idx on public.range_scanner_events(occurred_at desc);
create table if not exists public.range_daily_statistics(day date primary key,totals numeric[] not null check(array_length(totals,1)=9),updated_at timestamptz not null default now());
create table if not exists public.scanner_telegram_media(key text primary key check(key in ('BUY','SELL')),path text not null,file_id text,sha256 text);
alter table public.range_scanner_state enable row level security;
alter table public.range_scanner_trades enable row level security;
alter table public.range_scanner_events enable row level security;
alter table public.range_daily_statistics enable row level security;
alter table public.scanner_telegram_media enable row level security;
revoke all on public.range_scanner_state,public.range_scanner_trades,public.range_scanner_events,public.range_daily_statistics,public.scanner_telegram_media from public,anon,authenticated;
grant all on public.range_scanner_state,public.range_scanner_trades,public.range_scanner_events,public.range_daily_statistics,public.scanner_telegram_media to service_role;

-- signals,wins,losses,breakevens,open,net,gross gains,gross losses,BE activated.
create or replace function public.range_trade_metrics(p_status text,p_outcome text,p jsonb) returns numeric[]
language sql immutable set search_path=public as $$
 select array[1::numeric,case when p_outcome='WIN' then 1 else 0 end,case when p_outcome='SL' then 1 else 0 end,
 case when p_outcome='BE' then 1 else 0 end,case when p_status='OPEN' then 1 else 0 end,
 case when p_status='CLOSED' then coalesce((p->>'net')::numeric,0) else 0 end,
 case when p_status='CLOSED' then greatest(coalesce((p->>'net')::numeric,0),0) else 0 end,
 case when p_status='CLOSED' then greatest(-coalesce((p->>'net')::numeric,0),0) else 0 end,
 case when p->>'beAt' is not null then 1 else 0 end];
$$;
create or replace function public.sync_range_statistics() returns trigger
language plpgsql security definer set search_path=public as $$
declare d date; m numeric[];
begin
 if tg_op='UPDATE' and old.bar_at=new.bar_at and public.range_trade_metrics(old.status,old.outcome,old.payload)=public.range_trade_metrics(new.status,new.outcome,new.payload) then return new; end if;
 if tg_op in ('UPDATE','DELETE') then
  d:=(old.bar_at at time zone 'America/Bogota')::date;m:=public.range_trade_metrics(old.status,old.outcome,old.payload);
  update public.range_daily_statistics s set totals=array(select s.totals[i]-m[i] from generate_series(1,9) i),updated_at=now() where day=d;
  update public.range_scanner_state s set totals=array(select s.totals[i]-m[i] from generate_series(1,9) i),statistics_version=now() where id;
 end if;
 if tg_op in ('INSERT','UPDATE') then
  d:=(new.bar_at at time zone 'America/Bogota')::date;m:=public.range_trade_metrics(new.status,new.outcome,new.payload);
  insert into public.range_daily_statistics as s(day,totals) values(d,m) on conflict(day) do update set totals=array(select s.totals[i]+excluded.totals[i] from generate_series(1,9) i),updated_at=now();
  update public.range_scanner_state s set totals=array(select s.totals[i]+m[i] from generate_series(1,9) i),statistics_version=now() where id;return new;
 end if;return old;
end;$$;
drop trigger if exists range_statistics on public.range_scanner_trades;
create trigger range_statistics after insert or update or delete on public.range_scanner_trades for each row execute function public.sync_range_statistics();

create or replace function public.claim_range_tick() returns jsonb
language plpgsql security definer set search_path=public as $$
declare s public.range_scanner_state;l uuid:=gen_random_uuid();
begin
 select * into s from public.range_scanner_state where id and enabled and coalesce(lease_until,'-infinity')<=now() for update skip locked;
 if not found then return null;end if;
 update public.range_scanner_state set lease=l,lease_until=now()+interval '30 seconds' where id;
 return jsonb_build_object('lease',l,'runtime',s.runtime);
end;$$;
create or replace function public.fail_range_tick(p_lease uuid) returns void
language sql security definer set search_path=public as $$
 update public.range_scanner_state set lease=null,lease_until=null,last_error='RANGE_UNAVAILABLE',updated_at=now() where id and lease=p_lease;
$$;
create or replace function public.complete_range_tick(p_lease uuid,p_runtime jsonb,p_trades jsonb,p_events jsonb) returns boolean
language plpgsql security definer set search_path=public as $$
declare s public.range_scanner_state;t jsonb;e jsonb;tid uuid;eid uuid;at_time timestamptz;p jsonb;title text;body text;
begin
 select * into s from public.range_scanner_state where id for update;
 if not found or not s.enabled or p_lease is null or s.lease is distinct from p_lease or s.lease_until is null or s.lease_until<now() then return false;end if;
 if jsonb_typeof(p_runtime) is distinct from 'object' or octet_length(p_runtime::text)>32768 or jsonb_typeof(p_trades) is distinct from 'array' or jsonb_array_length(p_trades)>2
 or jsonb_typeof(p_events) is distinct from 'array' or jsonb_array_length(p_events)>3 then raise exception 'Invalid range batch';end if;
 for t in select value from jsonb_array_elements(p_trades) loop
  if t->>'strategy' is distinct from 'RANGE777' or t->>'source' is distinct from 'gold-api' or t->>'symbol' is distinct from 'XAUUSD'
   or coalesce(t->>'side','') not in ('BUY','SELL') or coalesce(t->>'status','') not in ('OPEN','CLOSED') or (t->>'timeframeMinutes')::integer is distinct from 5
   or jsonb_typeof(t->'entry') is distinct from 'number' or jsonb_typeof(t->'sl') is distinct from 'number'
   or t->>'key' is null or t->>'barAt' is null then raise exception 'Invalid range trade';end if;
  insert into public.range_scanner_trades(trade_key,bar_at,status,outcome,payload) values(t->>'key',(t->>'barAt')::timestamptz,t->>'status',t->>'outcome',t)
   on conflict(trade_key) do update set status=excluded.status,outcome=excluded.outcome,payload=excluded.payload;
 end loop;
 for e in select value from jsonb_array_elements(p_events) loop
  p:=e->'payload';at_time:=(e->>'occurredAt')::timestamptz;
  if coalesce(e->>'type','') not in ('SIGNAL','BE','CLOSED') or at_time is null or at_time<now()-interval '2 minutes' or at_time>now()+interval '15 seconds' then raise exception 'Invalid range event';end if;
  select id into tid from public.range_scanner_trades where trade_key=e->>'tradeKey';
  if tid is null then raise exception 'Missing range trade';end if;
  insert into public.range_scanner_events(trade_id,type,occurred_at,payload) values(tid,e->>'type',at_time,p) on conflict(trade_id,type) do nothing returning id into eid;
  if eid is not null then
   title:=(case when e->>'type'='SIGNAL' then '🔵 '||(p->>'side') when e->>'type'='BE' then '✅ BE activado' when p->>'outcome'='WIN' then '✅ CIERRE positivo' when p->>'outcome'='BE' then '✅ BE · Cierre' else '🔴 SL' end)||' · Galaxy Aurum Bot · XAUUSD · 5m';
   body:='🔵 Entrada '||round((p->>'entry')::numeric,3)||' | 🔴 SL '||round((p->>'sl')::numeric,3)||' | BE desde +$5 · Trailing $5';
   if e->>'type'='CLOSED' then body:=body||' | Salida observada '||round((p->>'exit')::numeric,3);end if;
   insert into public.notifications(user_id,type,title,body,resource_type,resource_id) select id,'SCANNER_SIGNAL',title,body,'RangeEvent',eid from public.profiles where status='ACTIVE' and not is_guest and public.has_active_membership(id);
   if exists(select 1 from public.scanner_telegram_settings where id and enabled and at_time>=activated_at) then
    insert into public.scanner_telegram_jobs(dedupe_key,kind,payload,expires_at) values('range:'||eid,'EVENT',jsonb_build_object('strategy','RANGE777','type',e->>'type','tradeId',tid,'trade',p,'occurredAt',at_time),now()+interval '5 minutes') on conflict(dedupe_key) do nothing;
   end if;
  end if;
 end loop;
 update public.range_scanner_state set runtime=p_runtime,lease=null,lease_until=null,updated_at=now(),last_error=null where id;
 if jsonb_array_length(p_events)>0 then perform public.dispatch_pending_push();perform public.dispatch_scanner_telegram();end if;
 return true;
end;$$;

create or replace function public.range_report(p_from date,p_to date) returns jsonb
language sql stable security definer set search_path=public as $$
 with days as (select * from public.range_daily_statistics where day between p_from and p_to and totals[1]>0),
 ranked as (select day,totals[2] wins,totals[3] losses,totals[4] breakevens,totals[2]*100/(totals[2]+totals[3]+totals[4]) rate from days where totals[2]+totals[3]+totals[4]>0)
 select jsonb_build_object('strategy','RANGE777','from',p_from,'to',p_to,'asOf',now(),'signals',coalesce(sum(totals[1]),0),'wins',coalesce(sum(totals[2]),0),
 'losses',coalesce(sum(totals[3]),0),'breakevens',coalesce(sum(totals[4]),0),'open',coalesce(sum(totals[5]),0),'net',coalesce(sum(totals[6]),0),
 'gain',coalesce(sum(totals[7]),0),'loss',coalesce(sum(totals[8]),0),'protected',coalesce(sum(totals[9]),0),'signalDays',count(*),
 'bestDay',(select to_jsonb(r) from ranked r order by rate desc,wins+losses+breakevens desc,day limit 1)) from days;
$$;
create or replace function public.get_range_trade(p_limit integer default 40) returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare u uuid:=public.require_registered_member();
begin
 return (select jsonb_build_object('strategy','RANGE777','signals',s.totals[1],'wins',s.totals[2],'losses',s.totals[3],'breakevens',s.totals[4],'open',s.totals[5],'protected',s.totals[9],'enabled',s.enabled,'startedAt',s.started_at,'lastQuoteAt',s.runtime->'lastQuoteAt',
 'ready',coalesce(jsonb_array_length(s.runtime->'bars'),0)>=21,'completedBars',coalesce(jsonb_array_length(s.runtime->'bars'),0),'requiredBars',21,
 'price',s.runtime#>'{bar,close}','updatedAt',s.updated_at,'statisticsVersion',s.statistics_version,
 'trades',coalesce((select jsonb_agg(t.payload order by t.bar_at desc) from (select payload,bar_at from public.range_scanner_trades order by bar_at desc limit greatest(1,least(coalesce(p_limit,40),100))) t),'[]'::jsonb),
 'events',coalesce((select jsonb_agg(jsonb_build_object('id',id,'type',type,'at',occurred_at,'payload',payload) order by occurred_at desc) from (select * from public.range_scanner_events order by occurred_at desc limit 100) e),'[]'::jsonb)) from public.range_scanner_state s where id);
end;$$;
create or replace function public.get_range_analytics() returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare u uuid:=public.require_registered_member();
begin
 return jsonb_build_object('timezone','America/Bogota','days',coalesce((select jsonb_agg(jsonb_build_object('day',day,'signals',totals[1],'wins',totals[2],'losses',totals[3],'breakevens',totals[4],'open',totals[5],'net',totals[6],'gain',totals[7],'loss',totals[8],'protected',totals[9]) order by day) from public.range_daily_statistics where totals[1]>0),'[]'::jsonb));
end;$$;

revoke execute on function public.range_trade_metrics(text,text,jsonb),public.sync_range_statistics(),public.claim_range_tick(),public.fail_range_tick(uuid),public.complete_range_tick(uuid,jsonb,jsonb,jsonb),public.range_report(date,date),public.get_range_trade(integer),public.get_range_analytics() from public,anon,authenticated;
grant execute on function public.range_trade_metrics(text,text,jsonb),public.claim_range_tick(),public.fail_range_tick(uuid),public.complete_range_tick(uuid,jsonb,jsonb,jsonb),public.range_report(date,date) to service_role;
grant execute on function public.get_range_trade(integer),public.get_range_analytics() to authenticated;
create or replace function public.claim_push_delivery_jobs() returns table(job_id uuid,subscription_id uuid,subscription jsonb,notification jsonb)
language sql security definer set search_path=public as $$
  with candidates as (
    select j.id from public.push_delivery_jobs j
    join public.push_subscriptions s on s.id=j.subscription_id
    join public.notifications n on n.id=j.notification_id and n.user_id=s.user_id
    join public.profiles p on p.id=s.user_id
    left join public.meetings m on m.id=n.resource_id and n.resource_type='Meeting'
    where j.sent_at is null and j.attempts<5 and j.leased_until<=now()
    and n.read_at is null and n.created_at>now()-interval '24 hours' and p.status='ACTIVE' and not p.is_guest
    and (n.resource_type<>'Meeting' or (m.status='ACTIVE' and not m.locked and (m.scheduled_ends_at is null or m.scheduled_ends_at>now())))
    and (n.type<>'SCANNER_SIGNAL' or (public.has_active_membership(p.id) and exists(
      select 1 from public.scanner_events event where n.resource_type='ScannerEvent' and event.id=n.resource_id and event.occurred_at>now()-interval '5 minutes' union all select 1 from public.range_scanner_events event where n.resource_type='RangeEvent' and event.id=n.resource_id and event.occurred_at>now()-interval '5 minutes')))
    order by (n.type='SCANNER_SIGNAL') desc,j.created_at limit 50 for update of j skip locked
  ), claimed as (
    update public.push_delivery_jobs j set attempts=j.attempts+1,leased_until=now()+
      case when n.type='SCANNER_SIGNAL' then interval '20 seconds' else interval '2 minutes' end
    from candidates c,public.notifications n where j.id=c.id and n.id=j.notification_id returning j.*
  ) select c.id,s.id,s.subscription,jsonb_build_object('id',n.id,'type',n.type,'title',n.title,'body',n.body,'actorId',n.actor_id,
    'meetingId',m.id,'roomCode',m.room_code,'userId',n.user_id,'createdAt',n.created_at)
  from claimed c join public.push_subscriptions s on s.id=c.subscription_id
  join public.notifications n on n.id=c.notification_id left join public.meetings m on m.id=n.resource_id and n.resource_type='Meeting';
$$;
create or replace function public.enqueue_scanner_telegram_reports(p_now timestamptz default now()) returns void
language plpgsql security definer set search_path=public as $$
declare v_active timestamptz; v_local timestamp:=p_now at time zone 'America/Bogota'; v_start date; v_due timestamptz; v_kind text; v_key text;
begin
  select activated_at into v_active from public.scanner_telegram_settings where id and enabled;
  if not found or v_active is null then return; end if;
  update public.scanner_telegram_jobs set state=case when expires_at<=now() then 'expired' else 'failed' end,lease_token=null
    where state='pending' and leased_until<=now() and (expires_at<=now() or attempts>=8);
  foreach v_kind in array array['WEEKLY','MONTHLY'] loop
    v_start:=date_trunc(case when v_kind='WEEKLY' then 'week' else 'month' end,v_local)::date;
    v_due:=(v_start::timestamp+interval '8 hours') at time zone 'America/Bogota';
    if p_now<v_due or v_due<v_active then continue; end if;
    v_key:=lower(v_kind)||':'||v_start;
    insert into public.scanner_telegram_jobs(dedupe_key,kind,payload,expires_at)
      values(v_key,v_kind,public.scanner_telegram_report((v_start-case when v_kind='WEEKLY' then interval '7 days' else interval '1 month' end)::date,v_start-1),p_now+interval '2 days')
      on conflict(dedupe_key) do nothing;
    if exists(select 1 from public.range_scanner_state where id and enabled and started_at<=v_due) then
      insert into public.scanner_telegram_jobs(dedupe_key,kind,payload,expires_at)
        values('range:'||v_key,v_kind,public.range_report((v_start-case when v_kind='WEEKLY' then interval '7 days' else interval '1 month' end)::date,v_start-1),p_now+interval '2 days') on conflict(dedupe_key) do nothing;
    end if;
  end loop;
  -- Bounded delivery metadata retention; never touch the scanner's ledger.
  delete from public.scanner_telegram_jobs where (state='sent' and sent_at<now()-interval '45 days') or (state in ('failed','expired') and created_at<now()-interval '45 days');
  perform public.dispatch_scanner_telegram();
end; $$;
revoke execute on function public.claim_push_delivery_jobs(),public.enqueue_scanner_telegram_reports(timestamptz) from public,anon,authenticated;
grant execute on function public.claim_push_delivery_jobs(),public.enqueue_scanner_telegram_reports(timestamptz) to service_role;
notify pgrst,'reload schema';
commit;

-- Strategy controls and immediate Telegram dispatch.
begin;
-- Pause entries independently while keeping the shared feed and open trades live.
alter table public.scanner_streams add column if not exists signals_enabled boolean not null default true;
alter table public.range_scanner_state add column if not exists signals_enabled boolean not null default true;
alter table public.scanner_telegram_media drop constraint if exists scanner_telegram_media_key_check;
alter table public.scanner_telegram_media add constraint scanner_telegram_media_key_check check(key in ('BUY','SELL','AURUM'));

create or replace function public.get_trade_strategies() returns jsonb
language plpgsql stable security definer set search_path=public,auth as $$
declare u uuid:=public.require_admin();
begin
 if not exists(select 1 from auth.users where id=u and lower(email)='elkin56ty@gmail.com') then raise exception 'Acceso reservado.' using errcode='42501';end if;
 return jsonb_build_object('OPUS',(select signals_enabled from public.scanner_streams where id='xauusd-5m'),
 'RANGE777',(select signals_enabled from public.range_scanner_state where id));
end;$$;
create or replace function public.set_trade_strategy(p_strategy text,p_enabled boolean) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare u uuid:=public.require_admin();
begin
 if not exists(select 1 from auth.users where id=u and lower(email)='elkin56ty@gmail.com') then raise exception 'Acceso reservado.' using errcode='42501';end if;
 if p_enabled is null or p_strategy is null or p_strategy not in ('OPUS','RANGE777') then raise exception 'Estrategia no válida.';end if;
 if p_strategy='OPUS' then update public.scanner_streams set signals_enabled=p_enabled where id='xauusd-5m';
 else update public.range_scanner_state set signals_enabled=p_enabled where id;end if;
 return public.get_trade_strategies();
end;$$;
revoke execute on function public.get_trade_strategies(),public.set_trade_strategy(text,boolean) from public,anon,authenticated;
grant execute on function public.get_trade_strategies(),public.set_trade_strategy(text,boolean) to authenticated;

create or replace function public.claim_scanner_tick() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_stream public.scanner_streams; v_lease uuid:=gen_random_uuid();
begin
  select * into v_stream from public.scanner_streams where id='xauusd-5m' and enabled and provider is not null
    and next_poll_at<=now() and coalesce(lease_until,'-infinity')<=now() for update skip locked;
  if not found then return null; end if;
  update public.scanner_streams set lease_id=v_lease,lease_until=now()+interval '90 seconds',next_poll_at=now()+interval '14 seconds' where id=v_stream.id;
  return jsonb_build_object('lease',v_lease,'provider',v_stream.provider,'settings',v_stream.settings,'runtime',v_stream.runtime,'signalsEnabled',v_stream.signals_enabled);
end; $$;

create or replace function public.claim_range_tick() returns jsonb
language plpgsql security definer set search_path=public as $$
declare s public.range_scanner_state;l uuid:=gen_random_uuid();
begin
 select * into s from public.range_scanner_state where id and enabled and coalesce(lease_until,'-infinity')<=now() for update skip locked;
 if not found then return null;end if;
 update public.range_scanner_state set lease=l,lease_until=now()+interval '30 seconds' where id;
 return jsonb_build_object('lease',l,'runtime',s.runtime,'signalsEnabled',s.signals_enabled);
end;$$;

create or replace function public.complete_scanner_tick(p_lease uuid,p_provider text,p_settings jsonb,p_runtime jsonb,p_trades jsonb default '[]',p_events jsonb default '[]') returns boolean
language plpgsql security definer set search_path=public as $$
declare v_stream public.scanner_streams; v_trade jsonb; v_event jsonb; v_trade_id uuid; v_event_id uuid;
  v_payload jsonb; v_detected timestamptz; v_bar timestamptz; v_body text; v_title text;
begin
  select * into v_stream from public.scanner_streams where id='xauusd-5m' for update;
  if not found or not v_stream.enabled or v_stream.lease_id is distinct from p_lease
    or v_stream.provider is distinct from p_provider or v_stream.settings is distinct from p_settings then return false; end if;
  if jsonb_typeof(p_runtime) is distinct from 'object' or octet_length(p_runtime::text)>65536 then raise exception 'Invalid scanner state'; end if;
  if jsonb_typeof(p_trades) is distinct from 'array' or jsonb_array_length(p_trades)>2
    or jsonb_typeof(p_events) is distinct from 'array' or jsonb_array_length(p_events)>5 then raise exception 'Invalid scanner batch'; end if;
  -- Serialize entry publication with the administrator's pause switch.
  if not v_stream.signals_enabled and exists(select 1 from jsonb_array_elements(p_events) as incoming(value) where incoming.value->>'type'='SIGNAL') then
    update public.scanner_streams set lease_id=null,lease_until=null,next_poll_at=now() where id=v_stream.id;
    return false;
  end if;
  for v_trade in select value from jsonb_array_elements(p_trades) loop
    v_detected:=(v_trade->>'detectedAt')::timestamptz; v_bar:=(v_trade->>'barAt')::timestamptz;
    if v_trade->>'symbol' is distinct from 'XAUUSD' or v_trade->>'source' is distinct from p_provider
      or coalesce(v_trade->>'side','') not in ('BUY','SELL') or coalesce(v_trade->>'status','') not in ('OPEN','CLOSED')
      or v_trade->>'key' is null or v_detected is null or v_bar is null
      or (v_trade->>'timeframeMinutes')::integer is distinct from 5
      or jsonb_typeof(v_trade->'entry') is distinct from 'number' or jsonb_typeof(v_trade->'sl') is distinct from 'number'
      or jsonb_typeof(v_trade->'tp1') is distinct from 'number' or jsonb_typeof(v_trade->'tp2') is distinct from 'number'
      or jsonb_typeof(v_trade->'tp3') is distinct from 'number' then raise exception 'Invalid scanner trade'; end if;
    insert into public.scanner_trades(stream_id,trade_key,bar_at,side,status,outcome,payload)
      values(v_stream.id,v_trade->>'key',v_bar,v_trade->>'side',v_trade->>'status',v_trade->>'outcome',v_trade)
      on conflict(trade_key) do update set status=excluded.status,outcome=excluded.outcome,payload=excluded.payload;
  end loop;
  for v_event in select value from jsonb_array_elements(p_events) loop
    v_payload:=v_event->'payload'; v_detected:=(v_event->>'occurredAt')::timestamptz;
    if coalesce(v_event->>'type','') not in ('SIGNAL','TP1','TP2','TP3','SL') or v_detected is null
      or v_detected<now()-interval '2 minutes' or v_detected>now()+interval '15 seconds' then raise exception 'Invalid scanner event'; end if;
    select id into v_trade_id from public.scanner_trades where stream_id=v_stream.id and trade_key=v_event->>'tradeKey';
    if v_trade_id is null then raise exception 'Missing scanner trade'; end if;
    insert into public.scanner_events(trade_id,type,occurred_at,payload) values(v_trade_id,v_event->>'type',v_detected,v_payload)
      on conflict(trade_id,type) do nothing returning id into v_event_id;
    if v_event_id is not null then
      v_body:='🔵 Entrada '||round((v_payload->>'entry')::numeric,3)||' | 🔴 SL '||round((v_payload->>'sl')::numeric,3)
        ||' | '||(case when coalesce((v_payload->>'hit1')::boolean,false) then '✅' else '🎯' end)||' TP1 '||round((v_payload->>'tp1')::numeric,3)
        ||' | '||(case when coalesce((v_payload->>'hit2')::boolean,false) then '✅' else '🎯' end)||' TP2 '||round((v_payload->>'tp2')::numeric,3)
        ||' | '||(case when coalesce((v_payload->>'hit3')::boolean,false) then '✅' else '🎯' end)||' TP3 '||round((v_payload->>'tp3')::numeric,3);
      v_title:=(case when v_event->>'type'='SIGNAL' then '🔵 '||(v_payload->>'side')||' · Entrada'
        when v_event->>'type'='SL' and v_payload->>'outcome'='WIN' then '🔴 SL · Salida tras TP · sin descuento'
        when v_event->>'type'='SL' then '🔴 SL · Salida'
        else '✅ '||(v_event->>'type')||' alcanzado' end)||' · XAUUSD · 5m';
      insert into public.notifications(user_id,type,title,body,resource_type,resource_id)
        select p.id,'SCANNER_SIGNAL',v_title,v_body,'ScannerEvent',v_event_id
        from public.profiles p where p.status='ACTIVE' and not p.is_guest and public.has_active_membership(p.id);
    end if;
  end loop;
  if jsonb_array_length(p_events)>0 then perform public.dispatch_pending_push(); end if;
  update public.scanner_streams set runtime=p_runtime,lease_id=null,lease_until=null,last_error=null,updated_at=now() where id=v_stream.id;
  return true;
end; $$;

create or replace function public.complete_range_tick(p_lease uuid,p_runtime jsonb,p_trades jsonb,p_events jsonb) returns boolean
language plpgsql security definer set search_path=public as $$
declare s public.range_scanner_state;t jsonb;e jsonb;tid uuid;eid uuid;at_time timestamptz;p jsonb;title text;body text;
begin
 select * into s from public.range_scanner_state where id for update;
 if not found or not s.enabled or p_lease is null or s.lease is distinct from p_lease or s.lease_until is null or s.lease_until<now() then return false;end if;
 if jsonb_typeof(p_runtime) is distinct from 'object' or octet_length(p_runtime::text)>32768 or jsonb_typeof(p_trades) is distinct from 'array' or jsonb_array_length(p_trades)>2
 or jsonb_typeof(p_events) is distinct from 'array' or jsonb_array_length(p_events)>3 then raise exception 'Invalid range batch';end if;
 if not s.signals_enabled and exists(select 1 from jsonb_array_elements(p_events) as incoming(value) where incoming.value->>'type'='SIGNAL') then
  update public.range_scanner_state set lease=null,lease_until=null where id;return false;
 end if;
 for t in select value from jsonb_array_elements(p_trades) loop
  if t->>'strategy' is distinct from 'RANGE777' or t->>'source' is distinct from 'gold-api' or t->>'symbol' is distinct from 'XAUUSD'
   or coalesce(t->>'side','') not in ('BUY','SELL') or coalesce(t->>'status','') not in ('OPEN','CLOSED') or (t->>'timeframeMinutes')::integer is distinct from 5
   or jsonb_typeof(t->'entry') is distinct from 'number' or jsonb_typeof(t->'sl') is distinct from 'number'
   or t->>'key' is null or t->>'barAt' is null then raise exception 'Invalid range trade';end if;
  insert into public.range_scanner_trades(trade_key,bar_at,status,outcome,payload) values(t->>'key',(t->>'barAt')::timestamptz,t->>'status',t->>'outcome',t)
   on conflict(trade_key) do update set status=excluded.status,outcome=excluded.outcome,payload=excluded.payload;
 end loop;
 for e in select value from jsonb_array_elements(p_events) loop
  p:=e->'payload';at_time:=(e->>'occurredAt')::timestamptz;
  if coalesce(e->>'type','') not in ('SIGNAL','BE','CLOSED') or at_time is null or at_time<now()-interval '2 minutes' or at_time>now()+interval '15 seconds' then raise exception 'Invalid range event';end if;
  select id into tid from public.range_scanner_trades where trade_key=e->>'tradeKey';
  if tid is null then raise exception 'Missing range trade';end if;
  insert into public.range_scanner_events(trade_id,type,occurred_at,payload) values(tid,e->>'type',at_time,p) on conflict(trade_id,type) do nothing returning id into eid;
  if eid is not null and (e->>'type'<>'BE' or ((p->>'sl')::numeric-(p->>'entry')::numeric)*case when p->>'side'='BUY' then 1 else -1 end>0) and not(e->>'type'='CLOSED' and p->>'outcome'='BE') then
   title:=(case when e->>'type'='SIGNAL' then '🔵 '||(p->>'side') when e->>'type'='BE' then '🛡 Beneficio protegido' when p->>'outcome'='WIN' then '🏆 SL Profit · Ganada' else '🔴 SL' end)||' · Galaxy Aurum Bot · XAUUSD · 5m';
   body:='🔵 Entrada '||round((p->>'entry')::numeric,3)||' | 🔴 SL '||round((p->>'sl')::numeric,3)||' | SL positivo desde +$10 · Trailing $5';
   if e->>'type'='CLOSED' then body:=body||case when p->>'accountingBasis'='STOP_LEVEL' then ' | SL Profit de la señal ' else ' | Salida observada ' end||round((p->>'exit')::numeric,3);end if;
   insert into public.notifications(user_id,type,title,body,resource_type,resource_id) select id,'SCANNER_SIGNAL',title,body,'RangeEvent',eid from public.profiles where status='ACTIVE' and not is_guest and public.has_active_membership(id);
   if exists(select 1 from public.scanner_telegram_settings where id and enabled and at_time>=activated_at) then
    insert into public.scanner_telegram_jobs(dedupe_key,kind,payload,expires_at) values('range:'||eid,'EVENT',jsonb_build_object('strategy','RANGE777','type',e->>'type','tradeId',tid,'trade',p,'occurredAt',at_time),now()+interval '5 minutes') on conflict(dedupe_key) do nothing;
   end if;
  end if;
 end loop;
 update public.range_scanner_state set runtime=p_runtime,lease=null,lease_until=null,updated_at=now(),last_error=null where id;
 if jsonb_array_length(p_events)>0 then perform public.dispatch_pending_push();perform public.dispatch_scanner_telegram();end if;
 return true;
end;$$;

create or replace function public.range_report(p_from date,p_to date) returns jsonb
language sql stable security definer set search_path=public as $$
 with days as (select * from public.range_daily_statistics where day between p_from and p_to and totals[1]>0),
 ranked as (select day,totals[2] wins,totals[3] losses,totals[4] breakevens,totals[2]*100/(totals[2]+totals[3]) rate from days where totals[2]+totals[3]>0)
 select jsonb_build_object('strategy','RANGE777','from',p_from,'to',p_to,'asOf',now(),'signals',coalesce(sum(totals[1]),0),'wins',coalesce(sum(totals[2]),0),
 'losses',coalesce(sum(totals[3]),0),'breakevens',coalesce(sum(totals[4]),0),'open',coalesce(sum(totals[5]),0),'net',coalesce(sum(totals[6]),0),
 'gain',coalesce(sum(totals[7]),0),'loss',coalesce(sum(totals[8]),0),'protected',coalesce(sum(totals[9]),0),'signalDays',count(*),
 'bestDay',(select to_jsonb(r) from ranked r order by rate desc,wins+losses desc,day limit 1)) from days;
$$;

create or replace function public.dispatch_scanner_telegram() returns void
language plpgsql security definer set search_path=public,vault,net as $$
declare v_url text; v_secret text;
begin
  if not exists(select 1 from public.scanner_telegram_jobs where state='pending' and attempts<8 and expires_at>now() and next_attempt_at<=now() and leased_until<=now()) then return; end if;
  update public.scanner_telegram_settings set dispatch_until=now()+interval '1 second'
    where id and enabled and dispatch_until<=now();
  if not found then return; end if;
  select decrypted_secret into v_url from vault.decrypted_secrets where name='galaxy_telegram_dispatch_url' limit 1;
  select decrypted_secret into v_secret from vault.decrypted_secrets where name='galaxy_telegram_dispatch_secret' limit 1;
  if v_url is null or v_secret is null then return; end if;
  perform net.http_post(url:=v_url,headers:=jsonb_build_object('Content-Type','application/json','x-galaxy-telegram-secret',v_secret),body:='{}'::jsonb,timeout_milliseconds:=30000);
exception when others then
  -- Telegram/pg_net availability must never roll back a live scanner result.
  return;
end; $$;
-- Retain Telegram's documented group limit (20/minute) and event priority.
-- Retry transient transport errors promptly; honour Telegram retry_after fully.

create or replace function public.finish_scanner_telegram_job(p_id bigint,p_lease uuid,p_status text,p_message_id bigint default null,p_retry_after integer default 0,p_code text default null) returns boolean
language plpgsql security definer set search_path=public as $$
declare v_attempts integer; v_delay integer;
begin
  if p_status not in ('sent','retry','failed') then raise exception 'Invalid delivery status'; end if;
  select attempts into v_attempts from public.scanner_telegram_jobs where id=p_id and lease_token=p_lease and state='pending' for update;
  if not found then return false; end if;
  v_delay:=least(86400,greatest(2*power(2,least(v_attempts-1,7))::integer,coalesce(p_retry_after,0)));
  update public.scanner_telegram_jobs set state=case when p_status='retry' and attempts<8 then 'pending' when p_status='retry' then 'failed' else p_status end,
    next_attempt_at=now()+make_interval(secs=>v_delay),leased_until='-infinity',lease_token=null,
    sent_at=case when p_status='sent' then now() end,telegram_message_id=p_message_id,last_code=left(p_code,32) where id=p_id;
  if p_retry_after>0 then update public.scanner_telegram_settings set next_send_at=greatest(next_send_at,now()+make_interval(secs=>least(p_retry_after,86400))) where id; end if;
  return true;
end; $$;
update public.range_scanner_trades set outcome='WIN',payload=payload||jsonb_build_object(
 'outcome','WIN','exitReason','SL_PROFIT','accountingBasis','STOP_LEVEL',
 'observedExit',coalesce(payload->'observedExit',payload->'exit'),
 'observedNet',coalesce(payload->'observedNet',payload->'net'),
 'exit',(payload->>'sl')::numeric,
 'net',round(((payload->>'sl')::numeric-(payload->>'entry')::numeric)*case when payload->>'side'='BUY' then 1 else -1 end,6))
where status='CLOSED' and ((payload->>'sl')::numeric-(payload->>'entry')::numeric)*case when payload->>'side'='BUY' then 1 else -1 end>0
and payload->>'accountingBasis' is distinct from 'STOP_LEVEL';
update public.range_scanner_events e set payload=t.payload from public.range_scanner_trades t
where e.trade_id=t.id and e.type='CLOSED' and t.payload->>'accountingBasis'='STOP_LEVEL' and e.payload is distinct from t.payload;
update public.scanner_telegram_jobs j set payload=j.payload||jsonb_build_object('trade',t.payload,'historicalSlProfitCorrection',true)
from public.range_scanner_trades t where j.kind='EVENT' and j.payload->>'strategy'='RANGE777'
and j.payload->>'type'='CLOSED' and j.payload->>'tradeId'=t.id::text and t.payload->>'accountingBasis'='STOP_LEVEL'
and j.payload->'trade' is distinct from t.payload;
update public.notifications n set title='🏆 SL Profit · Ganada · Galaxy Aurum Bot · XAUUSD · 5m',
body='Entrada '||(e.payload->>'entry')||' | SL '||(e.payload->>'sl')||' | SL Profit de la señal '||(e.payload->>'exit')
from public.range_scanner_events e where n.resource_type='RangeEvent' and n.resource_id=e.id
and e.type='CLOSED' and e.payload->>'accountingBasis'='STOP_LEVEL';
update public.range_scanner_state s set runtime=jsonb_set(s.runtime,'{trade}',t.payload)
from public.range_scanner_trades t where s.runtime#>>'{trade,key}'=t.trade_key and t.payload->>'accountingBasis'='STOP_LEVEL';

-- Do not deliver obsolete protection-only messages left in the old queue.
update public.scanner_telegram_jobs set state='expired',lease_token=null
where state='pending' and leased_until<=now() and payload->>'strategy'='RANGE777'
and ((payload->>'type'='BE' and ((payload#>>'{trade,sl}')::numeric-(payload#>>'{trade,entry}')::numeric)*case when payload#>>'{trade,side}'='BUY' then 1 else -1 end<=0) or (payload->>'type'='CLOSED' and payload#>>'{trade,outcome}'='BE'));
do $$begin
 if exists(select 1 from pg_extension where extname='pg_cron') then
  if exists(select 1 from cron.job where jobname='galaxy-scanner-telegram') then perform cron.unschedule('galaxy-scanner-telegram');end if;
  perform cron.schedule('galaxy-scanner-telegram','1 second','select public.dispatch_scanner_telegram();');
 end if;
end;$$;
notify pgrst,'reload schema';
commit;

-- Immediate delivery and disabled strategy access.
begin;
-- Only two non-sensitive availability flags are readable through Realtime.
create table if not exists public.trade_strategy_access (
 strategy text primary key check(strategy in ('OPUS','RANGE777')),
 enabled boolean not null, updated_at timestamptz not null default now()
);
alter table public.trade_strategy_access enable row level security;
revoke all on public.trade_strategy_access from public,anon,authenticated;
grant select on public.trade_strategy_access to authenticated;
grant all on public.trade_strategy_access to service_role;
drop policy if exists trade_strategy_access_read on public.trade_strategy_access;
create policy trade_strategy_access_read on public.trade_strategy_access for select to authenticated using(true);
insert into public.trade_strategy_access(strategy,enabled)
select 'OPUS',enabled and signals_enabled from public.scanner_streams where id='xauusd-5m'
union all select 'RANGE777',enabled and signals_enabled from public.range_scanner_state where id
on conflict(strategy) do update set enabled=excluded.enabled,updated_at=now();

create or replace function public.sync_trade_strategy_access() returns trigger
language plpgsql security definer set search_path=public as $$
begin
 insert into public.trade_strategy_access(strategy,enabled)
 values(case when tg_table_name='scanner_streams' then 'OPUS' else 'RANGE777' end,new.enabled and new.signals_enabled)
 on conflict(strategy) do update set enabled=excluded.enabled,updated_at=clock_timestamp();
 return new;
end;$$;
drop trigger if exists scanner_strategy_access on public.scanner_streams;
create trigger scanner_strategy_access after update of enabled,signals_enabled on public.scanner_streams
for each row when(new.id='xauusd-5m') execute function public.sync_trade_strategy_access();
drop trigger if exists range_strategy_access on public.range_scanner_state;
create trigger range_strategy_access after update of enabled,signals_enabled on public.range_scanner_state
for each row execute function public.sync_trade_strategy_access();

create or replace function public.get_trade_strategy_access() returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare u uuid:=public.require_registered_member();
begin
 return (select jsonb_object_agg(strategy,enabled)||jsonb_build_object('updatedAt',max(updated_at)) from public.trade_strategy_access);
end;$$;
create or replace function public.assert_trade_strategy_active(p_strategy text) returns void
language plpgsql stable security definer set search_path=public as $$
begin
 if not exists(select 1 from public.trade_strategy_access where strategy=p_strategy and enabled) then
  raise exception 'Esta estrategia está temporalmente desactivada.' using errcode='42501';
 end if;
end;$$;
revoke execute on function public.sync_trade_strategy_access(),public.assert_trade_strategy_active(text),public.get_trade_strategy_access() from public,anon,authenticated;
grant execute on function public.get_trade_strategy_access() to authenticated;
do $$begin
 if exists(select 1 from pg_publication where pubname='supabase_realtime') and not exists(
  select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='trade_strategy_access') then
  alter publication supabase_realtime add table public.trade_strategy_access;
 end if;
end;$$;

-- Reserve at most one send/second per recipient, and 20/minute per group.
-- Short bursts no longer incur an unconditional 3.1-second delay per event.
create table if not exists public.scanner_telegram_send_slots (
 id bigint generated by default as identity primary key,
 recipient_id bigint not null, reserved_at timestamptz not null default now(),
 job_id bigint not null references public.scanner_telegram_jobs(id) on delete cascade
);
create index if not exists scanner_telegram_slots_recipient_idx on public.scanner_telegram_send_slots(recipient_id,reserved_at);
alter table public.scanner_telegram_send_slots enable row level security;
revoke all on public.scanner_telegram_send_slots from public,anon,authenticated;
grant all on public.scanner_telegram_send_slots to service_role;
grant usage,select on sequence public.scanner_telegram_send_slots_id_seq to service_role;
create or replace function public.claim_scanner_telegram_job() returns jsonb
language plpgsql security definer set search_path=public as $$
declare s public.scanner_telegram_settings;j public.scanner_telegram_jobs;l uuid:=gen_random_uuid();
 c bigint;r bigint;n integer;first_send timestamptz;last_send timestamptz;due timestamptz;
begin
 select * into s from public.scanner_telegram_settings where id and enabled for update skip locked;
 if not found then return null;end if;
 update public.scanner_telegram_jobs set state='expired',lease_token=null where state='pending' and expires_at<=now() and leased_until<=now();
 select * into j from public.scanner_telegram_jobs where state='pending' and attempts<8 and expires_at>now() and next_attempt_at<=now() and leased_until<=now()
 order by case when kind='EVENT' and payload->>'type'='SIGNAL' then 0 when kind='EVENT' then 1 when kind in ('WEEKLY','MONTHLY','PHOTO') then 2 else 3 end,id
 limit 1 for update skip locked;
 if not found then return null;end if;
 if s.next_send_at>now() then return jsonb_build_object('waitMs',ceil(extract(epoch from(s.next_send_at-now()))*1000));end if;
 select chat_id into c from public.telegram_community_config where id;
 r:=coalesce(j.recipient_id,c,0);
 -- Concurrent drains must not reorder messages that are already in flight.
 if exists(select 1 from public.scanner_telegram_jobs where state='pending' and lease_token is not null and leased_until>now() and coalesce(recipient_id,c,0)=r) then
  return jsonb_build_object('waitMs',250);
 end if;
 delete from public.scanner_telegram_send_slots where reserved_at<=now()-interval '60 seconds';
 select count(*),min(reserved_at),max(reserved_at) into n,first_send,last_send from public.scanner_telegram_send_slots where recipient_id=r;
 due:=coalesce(last_send+interval '1.05 seconds','-infinity');
 if r<=0 and n>=20 then due:=greatest(due,first_send+interval '60 seconds');end if;
 if due>now() then return jsonb_build_object('waitMs',ceil(extract(epoch from(due-now()))*1000));end if;
 insert into public.scanner_telegram_send_slots(recipient_id,job_id) values(r,j.id);
 update public.scanner_telegram_jobs set attempts=attempts+1,leased_until=now()+interval '60 seconds',lease_token=l where id=j.id;
 return jsonb_build_object('job',jsonb_build_object('id',j.id,'lease',l,'kind',j.kind,'payload',j.payload,'chatId',coalesce(j.recipient_id,c)));
end;$$;
revoke execute on function public.claim_scanner_telegram_job() from public,anon,authenticated;
grant execute on function public.claim_scanner_telegram_job() to service_role;

-- Read RPC guards are installed below; service processing continues on pause.

create or replace function public.get_black_galaxy_trade(p_limit integer default 40) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_result jsonb;
begin
 perform public.assert_trade_strategy_active('OPUS');
  select jsonb_build_object('enabled',stream.enabled,'startedAt',stream.tracking_started_at,
    'lastQuoteAt',stream.runtime->'lastQuoteAt','price',stream.runtime#>'{bar,close}',
    'ready',coalesce((stream.runtime#>>'{previous,count}')::integer,0)>=9,
    'signals',coalesce(stats.signals,0),'wins',coalesce(stats.wins,0),'losses',coalesce(stats.losses,0),'ignored',coalesce(stats.ignored,0),
    'statisticsVersion',stats.version,
    'trades',coalesce((select jsonb_agg(item.payload order by item.bar_at desc) from
      (select payload,bar_at from public.scanner_trades order by bar_at desc limit greatest(1,least(coalesce(p_limit,40),100))) item),'[]'::jsonb),
    'events',coalesce((select jsonb_agg(jsonb_build_object('id',event.id,'type',event.type,'at',event.occurred_at,'tradeKey',trade.trade_key,'payload',event.payload) order by event.occurred_at desc)
      from (select * from public.scanner_events order by occurred_at desc limit 100) event join public.scanner_trades trade on trade.id=event.trade_id),'[]'::jsonb))
  into v_result from public.scanner_streams stream cross join
    (select sum(totals[1]) signals,sum(totals[2]) wins,sum(totals[3]) losses,sum(totals[4]) ignored,max(updated_at) version from public.scanner_daily_statistics) stats
  where stream.id='xauusd-5m';
  return v_result;
end; $$;

create or replace function public.get_scanner_analytics() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member();
begin
 perform public.assert_trade_strategy_active('OPUS');
  return jsonb_build_object('timezone','America/Bogota','updatedAt',(select max(updated_at) from public.scanner_daily_statistics),
    'days',coalesce((select jsonb_agg(jsonb_build_object('day',day,'signals',totals[1],'wins',totals[2],'losses',totals[3],
      'ignored',totals[4],'open',totals[5],'gain',totals[6],'loss',totals[7],'hits',jsonb_build_array(totals[8],totals[9],totals[10]),
      'peakGain',totals[11],'targets',targets) order by day)
      from public.scanner_daily_statistics where totals[1]>0),'[]'::jsonb));
end; $$;

create or replace function public.get_range_trade(p_limit integer default 40) returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare u uuid:=public.require_registered_member();
begin
 perform public.assert_trade_strategy_active('RANGE777');
 return (select jsonb_build_object('strategy','RANGE777','signals',s.totals[1],'wins',s.totals[2],'losses',s.totals[3],'breakevens',s.totals[4],'open',s.totals[5],'protected',s.totals[9],'enabled',s.enabled,'startedAt',s.started_at,'lastQuoteAt',s.runtime->'lastQuoteAt',
 'ready',coalesce(jsonb_array_length(s.runtime->'bars'),0)>=21,'completedBars',coalesce(jsonb_array_length(s.runtime->'bars'),0),'requiredBars',21,
 'price',s.runtime#>'{bar,close}','updatedAt',s.updated_at,'statisticsVersion',s.statistics_version,
 'trades',coalesce((select jsonb_agg(t.payload order by t.bar_at desc) from (select payload,bar_at from public.range_scanner_trades order by bar_at desc limit greatest(1,least(coalesce(p_limit,40),100))) t),'[]'::jsonb),
 'events',coalesce((select jsonb_agg(jsonb_build_object('id',id,'type',type,'at',occurred_at,'payload',payload) order by occurred_at desc) from (select * from public.range_scanner_events order by occurred_at desc limit 100) e),'[]'::jsonb)) from public.range_scanner_state s where id);
end;$$;

create or replace function public.get_range_analytics() returns jsonb
language plpgsql stable security definer set search_path=public as $$
declare u uuid:=public.require_registered_member();
begin
 perform public.assert_trade_strategy_active('RANGE777');
 return jsonb_build_object('timezone','America/Bogota','days',coalesce((select jsonb_agg(jsonb_build_object('day',day,'signals',totals[1],'wins',totals[2],'losses',totals[3],'breakevens',totals[4],'open',totals[5],'net',totals[6],'gain',totals[7],'loss',totals[8],'protected',totals[9]) order by day) from public.range_daily_statistics where totals[1]>0),'[]'::jsonb));
end;$$;

notify pgrst,'reload schema';
commit;

-- Galaxy Labs: isolated community demo laboratory.
begin;
-- Galaxy Labs: two community demo slots, member-private metadata and leased VPS work.
-- Passwords are RSA-OAEP ciphertext; the private decryption key exists only on the VPS.
create table if not exists public.galaxy_labs_runtime (
 id boolean primary key default true check(id),
 worker_seen_at timestamptz
);
insert into public.galaxy_labs_runtime(id) values(true) on conflict(id) do nothing;

-- Operator account identifiers remain in private deployment configuration, never source.
create table if not exists public.galaxy_labs_protected_accounts (
 login text primary key check(login ~ '^[1-9][0-9]{0,17}$')
);
alter table public.galaxy_labs_protected_accounts enable row level security;
revoke all on public.galaxy_labs_protected_accounts from public,anon,authenticated;
grant all on public.galaxy_labs_protected_accounts to service_role;

create table if not exists public.galaxy_labs_connections (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null unique references public.profiles(id) on delete restrict,
 slot smallint not null unique check(slot between 1 and 2),
 login text not null unique check(login ~ '^[1-9][0-9]{0,17}$'),
 server text not null default 'Deriv-Demo' check(server='Deriv-Demo'),
 symbol text not null default 'XAUUSD' check(symbol='XAUUSD'),
 timeframe text not null default 'M5' check(timeframe='M5'),
 encrypted_password text not null check(char_length(encrypted_password) between 64 and 2048 and encrypted_password ~ '^[A-Za-z0-9+/]+={0,2}$'),
 desired_state text not null default 'active' check(desired_state in ('active','paused','disconnected')),
 status text not null default 'pending' check(status in ('pending','provisioning','active','paused','disconnecting','error','reconnecting')),
 version bigint not null default 1 check(version>0),
 lease_token uuid,
 lease_until timestamptz,
 heartbeat jsonb,
 last_heartbeat_at timestamptz,
 message_code text not null default 'QUEUED' check(message_code in ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING')),
 created_at timestamptz not null default clock_timestamp(),
 updated_at timestamptz not null default clock_timestamp()
);

create table if not exists public.galaxy_labs_attempts (
 user_id uuid primary key references public.profiles(id) on delete cascade,
 window_started_at timestamptz not null default clock_timestamp(),
 attempts integer not null default 0
);
alter table public.galaxy_labs_connections enable row level security;
alter table public.galaxy_labs_runtime enable row level security;
alter table public.galaxy_labs_attempts enable row level security;
drop policy if exists galaxy_labs_own_metadata on public.galaxy_labs_connections;
create policy galaxy_labs_own_metadata on public.galaxy_labs_connections for select to authenticated using(user_id=auth.uid());
-- No direct member grants: even the owner of a row cannot select its ciphertext.
revoke all on public.galaxy_labs_connections,public.galaxy_labs_runtime,public.galaxy_labs_attempts from public,anon,authenticated;
grant all on public.galaxy_labs_connections,public.galaxy_labs_runtime,public.galaxy_labs_attempts to service_role;

create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language sql stable security definer set search_path=public as $$
 select jsonb_build_object('id',p_row.id,'login',p_row.login,'server',p_row.server,'symbol',p_row.symbol,
  'timeframe',p_row.timeframe,'status',case
   when p_row.desired_state='disconnected' then 'disconnecting'
   when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'reconnecting'
   else p_row.status end,
  'desiredState',p_row.desired_state,
  'messageCode',case when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'CONNECTION_LOST' else p_row.message_code end,
  'lastHeartbeatAt',p_row.last_heartbeat_at,'createdAt',p_row.created_at);
$$;

create or replace function public.get_galaxy_labs() returns jsonb
language plpgsql stable security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_count integer; v_row public.galaxy_labs_connections;
begin
 select count(*) into v_count from public.galaxy_labs_connections;
 select * into v_row from public.galaxy_labs_connections where user_id=v_user;
 return jsonb_build_object('capacity',2,'occupied',v_count,'available',greatest(0,2-v_count),
  'workerOnline',coalesce((select worker_seen_at>=clock_timestamp()-interval '45 seconds' from public.galaxy_labs_runtime where id),false),
  'connection',case when v_row.id is null then null else public.galaxy_lab_view(v_row) end);
end;$$;

create or replace function public.reserve_galaxy_lab(p_user uuid,p_login text,p_encrypted_password text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_slot smallint; v_row public.galaxy_labs_connections; v_attempt public.galaxy_labs_attempts;
begin
 if not exists(select 1 from public.profiles where id=p_user and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 if not exists(select 1 from public.galaxy_labs_protected_accounts) then raise exception 'SERVICE_UNAVAILABLE' using errcode='P0001';end if;
 if p_login is null or p_login !~ '^[1-9][0-9]{0,17}$' or exists(select 1 from public.galaxy_labs_protected_accounts where login=p_login) then raise exception 'INVALID_LOGIN' using errcode='P0001';end if;
 if p_encrypted_password is null or char_length(p_encrypted_password) not between 64 and 2048 or p_encrypted_password !~ '^[A-Za-z0-9+/]+={0,2}$' then raise exception 'INVALID_PASSWORD' using errcode='P0001';end if;
 -- Covers the global count, slot choice, member/account uniqueness and insertion in one transaction.
 perform pg_advisory_xact_lock(20261203,2);
 if exists(select 1 from public.galaxy_labs_connections where user_id=p_user) then raise exception 'CONNECTION_EXISTS' using errcode='P0001';end if;
 if exists(select 1 from public.galaxy_labs_connections where login=p_login) then raise exception 'ACCOUNT_ALREADY_CONNECTED' using errcode='P0001';end if;
 if not exists(select 1 from public.galaxy_labs_runtime where id and worker_seen_at>=clock_timestamp()-interval '45 seconds') then raise exception 'WORKER_OFFLINE' using errcode='P0001';end if;
 select candidate::smallint into v_slot from generate_series(1,2) candidate where not exists(select 1 from public.galaxy_labs_connections where slot=candidate) order by candidate limit 1;
 if v_slot is null then raise exception 'CAPACITY_FULL' using errcode='P0001';end if;
 insert into public.galaxy_labs_attempts(user_id) values(p_user) on conflict(user_id) do nothing;
 select * into v_attempt from public.galaxy_labs_attempts where user_id=p_user for update;
 if v_attempt.window_started_at<clock_timestamp()-interval '10 minutes' then
  update public.galaxy_labs_attempts set attempts=0,window_started_at=clock_timestamp() where user_id=p_user;
 elsif v_attempt.attempts>=6 then raise exception 'RATE_LIMITED' using errcode='P0001';end if;
 update public.galaxy_labs_attempts set attempts=attempts+1 where user_id=p_user;
 insert into public.galaxy_labs_connections(user_id,slot,login,encrypted_password) values(p_user,v_slot,p_login,p_encrypted_password) returning * into v_row;
 return jsonb_build_object('id',v_row.id,'slot',v_row.slot);
end;$$;

create or replace function public.request_galaxy_lab_action(p_connection_id uuid,p_action text) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_row public.galaxy_labs_connections; v_desired text;
begin
 if p_action is null or p_action not in ('pause','resume','disconnect') then raise exception 'INVALID_REQUEST' using errcode='P0001';end if;
 select * into v_row from public.galaxy_labs_connections where id=p_connection_id and user_id=v_user for update;
 if not found then raise exception 'CONNECTION_NOT_FOUND' using errcode='P0001';end if;
 if v_row.desired_state='disconnected' and p_action<>'disconnect' then raise exception 'INVALID_STATE' using errcode='P0001';end if;
 v_desired:=case p_action when 'pause' then 'paused' when 'resume' then 'active' else 'disconnected' end;
 if v_row.desired_state<>v_desired then
  update public.galaxy_labs_connections set desired_state=v_desired,version=version+1,lease_token=null,lease_until=null,
   status=case when v_desired='disconnected' then 'disconnecting' else 'provisioning' end,
   message_code=case when v_desired='disconnected' then 'DISCONNECTING' else 'PROVISIONING' end,updated_at=clock_timestamp()
   where id=v_row.id;
 end if;
 return public.get_galaxy_labs();
end;$$;

create or replace function public.claim_galaxy_lab_jobs() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_jobs jsonb;
begin
 update public.galaxy_labs_runtime set worker_seen_at=clock_timestamp() where id;
 -- Revoked community access never leaves a new-entry authorization running.
 update public.galaxy_labs_connections c set desired_state='disconnected',status='disconnecting',message_code='DISCONNECTING',
  version=version+1,lease_token=null,lease_until=null,updated_at=clock_timestamp()
  where c.desired_state<>'disconnected' and not exists(select 1 from public.profiles p where p.id=c.user_id and p.status='ACTIVE' and not p.is_guest);
 update public.galaxy_labs_connections set
  lease_token=case when lease_until is null or lease_until<clock_timestamp() then gen_random_uuid() else lease_token end,
  lease_until=clock_timestamp()+interval '30 seconds'
  where slot between 1 and 2;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'slot',slot,'login',login,'encryptedPassword',encrypted_password,
  'desiredState',desired_state,'version',version,'leaseToken',lease_token) order by slot),'[]'::jsonb) into v_jobs from public.galaxy_labs_connections;
 return jsonb_build_object('jobs',v_jobs,'pollAfter',5);
end;$$;

create or replace function public.report_galaxy_lab(p_id uuid,p_version bigint,p_lease_token uuid,p_status text,p_message_code text,p_heartbeat jsonb default null,p_credentials_removed boolean default false) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections; v_runtime_ok boolean; v_has_counts boolean;
begin
 select * into v_row from public.galaxy_labs_connections where id=p_id for update;
 if not found or v_row.version<>p_version or v_row.lease_token is distinct from p_lease_token or v_row.lease_until is null or v_row.lease_until<clock_timestamp() then return jsonb_build_object('accepted',false);end if;
 if p_status is null or p_status not in ('provisioning','active','paused','error','reconnecting','disconnected') or p_message_code is null or p_message_code not in
  ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING') then return jsonb_build_object('accepted',false);end if;
 v_has_counts:=coalesce(jsonb_typeof(p_heartbeat->'positions')='number' and jsonb_typeof(p_heartbeat->'orders')='number'
  and (p_heartbeat->>'positions')::numeric between 0 and 10000 and (p_heartbeat->>'orders')::numeric between 0 and 10000,false);
 if p_status='disconnected' then
  if v_row.desired_state<>'disconnected' or p_credentials_removed is distinct from true or not v_has_counts or
   (p_heartbeat->>'positions')::numeric<>0 or (p_heartbeat->>'orders')::numeric<>0 then return jsonb_build_object('accepted',false);end if;
  -- Only the worker can release the physical slot after stopping and removing its credentials.
  perform pg_advisory_xact_lock(20261203,2);
  delete from public.galaxy_labs_connections where id=v_row.id;
  return jsonb_build_object('accepted',true);
 end if;
 if v_row.desired_state='disconnected' and p_status in ('active','paused') then return jsonb_build_object('accepted',false);end if;
 v_runtime_ok:=coalesce(p_heartbeat->>'login'=v_row.login and p_heartbeat->>'server'='Deriv-Demo' and p_heartbeat->>'mode'='0'
  and p_heartbeat->>'symbol'='XAUUSD' and p_heartbeat->>'period'='5' and p_heartbeat->>'commandVersion'=v_row.version::text
  and p_heartbeat->'connected'='true'::jsonb and p_heartbeat->'initialized'='true'::jsonb
  and p_heartbeat->'terminalTradeAllowed'='true'::jsonb and p_heartbeat->'mqlTradeAllowed'='true'::jsonb
  and p_heartbeat->'accountTradeAllowed'='true'::jsonb and p_heartbeat->'accountExpertAllowed'='true'::jsonb and v_has_counts,false);
 if p_status in ('active','paused') and (not v_runtime_ok or v_row.desired_state<>p_status or
  p_heartbeat->'entryEnabled' is distinct from to_jsonb(p_status='active')) then return jsonb_build_object('accepted',false);end if;
 update public.galaxy_labs_connections set status=p_status,message_code=p_message_code,heartbeat=p_heartbeat,
  last_heartbeat_at=case when v_runtime_ok then clock_timestamp() else last_heartbeat_at end,updated_at=clock_timestamp()
  where id=v_row.id;
 return jsonb_build_object('accepted',true);
end;$$;

revoke all on function public.galaxy_lab_view(public.galaxy_labs_connections),public.get_galaxy_labs(),public.reserve_galaxy_lab(uuid,text,text),public.request_galaxy_lab_action(uuid,text),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.get_galaxy_labs(),public.request_galaxy_lab_action(uuid,text) to authenticated;
grant execute on function public.reserve_galaxy_lab(uuid,text,text),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) to service_role;
notify pgrst,'reload schema';

commit;

-- Galaxy Labs admin controls, explicit demo/real identity, and server-authoritative entry expiry.
-- Owner terminals and the private protected-account list are never administered here.
begin;

alter table public.galaxy_labs_connections add column if not exists account_type text not null default 'demo';
alter table public.galaxy_labs_connections add column if not exists expires_at timestamptz;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_server_check;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_account_type_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_account_type_check check(account_type in ('demo','real'));
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_account_server_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_account_server_check check(
 (account_type='demo' and server='Deriv-Demo') or (account_type='real' and server='DerivSVG-Server'));
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_message_code_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_message_code_check check(message_code in
 ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING'));

create or replace function public.is_galaxy_labs_admin() returns boolean
language sql stable security definer set search_path=public,auth as $$
 select exists(select 1 from auth.users u join public.profiles p on p.id=u.id
  where u.id=auth.uid() and lower(u.email)='elkin56ty@gmail.com' and p.status='ACTIVE' and not p.is_guest);
$$;

-- Idempotent transition: no positions are closed and no slot is freed by expiry.
create or replace function public.expire_galaxy_labs() returns void
language sql security definer set search_path=public as $$
 update public.galaxy_labs_connections set desired_state='paused',status='provisioning',message_code='PROVISIONING',
  version=version+1,lease_token=null,lease_until=null,updated_at=clock_timestamp()
 where desired_state='active' and expires_at is not null and expires_at<=clock_timestamp();
$$;

create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language sql stable security definer set search_path=public as $$
 select jsonb_build_object('id',p_row.id,'login',p_row.login,'server',p_row.server,'accountType',p_row.account_type,
  'symbol',p_row.symbol,'timeframe',p_row.timeframe,'expiresAt',p_row.expires_at,'version',p_row.version,
  'accountExpired',p_row.expires_at is not null and p_row.expires_at<=clock_timestamp(),
  'status',case when p_row.desired_state='disconnected' then 'disconnecting'
   when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'reconnecting'
   else p_row.status end,'desiredState',p_row.desired_state,
  'messageCode',case when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'CONNECTION_LOST' else p_row.message_code end,
  'lastHeartbeatAt',p_row.last_heartbeat_at,'createdAt',p_row.created_at,
  'proof',case when p_row.heartbeat is null then null else (select jsonb_object_agg(key,value) from jsonb_each(p_row.heartbeat)
   where key in ('login','server','mode','symbol','period','commandVersion','positions','orders','initialized','connected','terminalTradeAllowed','mqlTradeAllowed','accountTradeAllowed','accountExpertAllowed','entryEnabled')) end);
$$;

create or replace function public.get_galaxy_labs() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_count integer; v_row public.galaxy_labs_connections;
begin
 perform public.expire_galaxy_labs();
 select count(*) into v_count from public.galaxy_labs_connections;
 select * into v_row from public.galaxy_labs_connections where user_id=v_user;
 return jsonb_build_object('capacity',2,'occupied',v_count,'available',greatest(0,2-v_count),
  'workerOnline',coalesce((select worker_seen_at>=clock_timestamp()-interval '45 seconds' from public.galaxy_labs_runtime where id),false),
  'canAdmin',public.is_galaxy_labs_admin(),'serverNow',clock_timestamp(),
  'connection',case when v_row.id is null then null else public.galaxy_lab_view(v_row) end);
end;$$;

-- No p_user argument: authority is solely the authenticated JWT subject and current Auth email.
create or replace function public.get_galaxy_labs_admin() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_result jsonb; v_rows jsonb;
begin
 if not public.is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 v_result:=public.get_galaxy_labs();
 select coalesce(jsonb_agg(public.galaxy_lab_view(c)||jsonb_build_object('userId',c.user_id,'name',p.name,'username',p.username,'email',u.email) order by c.slot),'[]'::jsonb)
  into v_rows from public.galaxy_labs_connections c join public.profiles p on p.id=c.user_id join auth.users u on u.id=c.user_id;
 return v_result||jsonb_build_object('adminConnections',v_rows);
end;$$;

create or replace function public.admin_disconnect_galaxy_lab(p_connection_id uuid) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
begin
 if not public.is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 perform 1 from public.galaxy_labs_connections where id=p_connection_id for update;
 if not found then raise exception 'CONNECTION_NOT_FOUND' using errcode='P0001';end if;
 update public.galaxy_labs_connections set desired_state='disconnected',status='disconnecting',message_code='DISCONNECTING',
  version=version+1,lease_token=null,lease_until=null,updated_at=clock_timestamp()
 where id=p_connection_id and desired_state<>'disconnected';
 return public.get_galaxy_labs_admin();
end;$$;

create or replace function public.admin_set_galaxy_lab_expiry(p_connection_id uuid,p_duration_seconds integer) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_row public.galaxy_labs_connections;
begin
 if not public.is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 if p_duration_seconds is not null and (p_duration_seconds<1 or p_duration_seconds>2592000) then raise exception 'INVALID_REQUEST' using errcode='P0001';end if;
 perform public.expire_galaxy_labs();
 select * into v_row from public.galaxy_labs_connections where id=p_connection_id for update;
 if not found then raise exception 'CONNECTION_NOT_FOUND' using errcode='P0001';end if;
 if v_row.desired_state='disconnected' then raise exception 'INVALID_STATE' using errcode='P0001';end if;
 update public.galaxy_labs_connections set expires_at=case when p_duration_seconds is null then null else clock_timestamp()+make_interval(secs=>p_duration_seconds) end,
  version=version+1,lease_token=null,lease_until=null,status='provisioning',message_code='PROVISIONING',updated_at=clock_timestamp()
 where id=p_connection_id;
 return public.get_galaxy_labs_admin();
end;$$;

-- Remove the old signature to avoid ambiguous default-parameter overloads in PostgREST.
drop function if exists public.reserve_galaxy_lab(uuid,text,text);
create or replace function public.reserve_galaxy_lab(p_user uuid,p_login text,p_encrypted_password text,p_account_type text default 'demo') returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_slot smallint; v_row public.galaxy_labs_connections; v_attempt public.galaxy_labs_attempts;
begin
 if p_account_type is null or p_account_type not in ('demo','real') then raise exception 'INVALID_REQUEST' using errcode='P0001';end if;
 if not exists(select 1 from public.profiles where id=p_user and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 if not exists(select 1 from public.galaxy_labs_protected_accounts) then raise exception 'SERVICE_UNAVAILABLE' using errcode='P0001';end if;
 if p_login is null or p_login !~ '^[1-9][0-9]{0,17}$' or exists(select 1 from public.galaxy_labs_protected_accounts where login=p_login) then raise exception 'INVALID_LOGIN' using errcode='P0001';end if;
 if p_encrypted_password is null or char_length(p_encrypted_password) not between 64 and 2048 or p_encrypted_password !~ '^[A-Za-z0-9+/]+={0,2}$' then raise exception 'INVALID_PASSWORD' using errcode='P0001';end if;
 -- Covers the global count, slot choice, member/account uniqueness and insertion in one transaction.
 perform pg_advisory_xact_lock(20261203,2);
 if exists(select 1 from public.galaxy_labs_connections where user_id=p_user) then raise exception 'CONNECTION_EXISTS' using errcode='P0001';end if;
 if exists(select 1 from public.galaxy_labs_connections where login=p_login) then raise exception 'ACCOUNT_ALREADY_CONNECTED' using errcode='P0001';end if;
 if not exists(select 1 from public.galaxy_labs_runtime where id and worker_seen_at>=clock_timestamp()-interval '45 seconds') then raise exception 'WORKER_OFFLINE' using errcode='P0001';end if;
 select candidate::smallint into v_slot from generate_series(1,2) candidate where not exists(select 1 from public.galaxy_labs_connections where slot=candidate) order by candidate limit 1;
 if v_slot is null then raise exception 'CAPACITY_FULL' using errcode='P0001';end if;
 insert into public.galaxy_labs_attempts(user_id) values(p_user) on conflict(user_id) do nothing;
 select * into v_attempt from public.galaxy_labs_attempts where user_id=p_user for update;
 if v_attempt.window_started_at<clock_timestamp()-interval '10 minutes' then
  update public.galaxy_labs_attempts set attempts=0,window_started_at=clock_timestamp() where user_id=p_user;
 elsif v_attempt.attempts>=6 then raise exception 'RATE_LIMITED' using errcode='P0001';end if;
 update public.galaxy_labs_attempts set attempts=attempts+1 where user_id=p_user;
 insert into public.galaxy_labs_connections(user_id,slot,login,encrypted_password,account_type,server) values(p_user,v_slot,p_login,p_encrypted_password,p_account_type,case when p_account_type='real' then 'DerivSVG-Server' else 'Deriv-Demo' end) returning * into v_row;
 return jsonb_build_object('id',v_row.id,'slot',v_row.slot);
end;$$;


create or replace function public.request_galaxy_lab_action(p_connection_id uuid,p_action text) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_row public.galaxy_labs_connections; v_desired text;
begin
 perform public.expire_galaxy_labs();
 if p_action is null or p_action not in ('pause','resume','disconnect') then raise exception 'INVALID_REQUEST' using errcode='P0001';end if;
 select * into v_row from public.galaxy_labs_connections where id=p_connection_id and user_id=v_user for update;
 if not found then raise exception 'CONNECTION_NOT_FOUND' using errcode='P0001';end if;
 if v_row.desired_state='disconnected' and p_action<>'disconnect' then raise exception 'INVALID_STATE' using errcode='P0001';end if;
 if p_action='resume' and v_row.expires_at is not null and v_row.expires_at<=clock_timestamp() then raise exception 'ACCOUNT_EXPIRED' using errcode='P0001';end if;
 v_desired:=case p_action when 'pause' then 'paused' when 'resume' then 'active' else 'disconnected' end;
 if v_row.desired_state<>v_desired then
  update public.galaxy_labs_connections set desired_state=v_desired,version=version+1,lease_token=null,lease_until=null,
   status=case when v_desired='disconnected' then 'disconnecting' else 'provisioning' end,
   message_code=case when v_desired='disconnected' then 'DISCONNECTING' else 'PROVISIONING' end,updated_at=clock_timestamp()
   where id=v_row.id;
 end if;
 return public.get_galaxy_labs();
end;$$;


create or replace function public.claim_galaxy_lab_jobs() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_jobs jsonb;
begin
 perform public.expire_galaxy_labs();
 update public.galaxy_labs_runtime set worker_seen_at=clock_timestamp() where id;
 -- Revoked community access never leaves a new-entry authorization running.
 update public.galaxy_labs_connections c set desired_state='disconnected',status='disconnecting',message_code='DISCONNECTING',
  version=version+1,lease_token=null,lease_until=null,updated_at=clock_timestamp()
  where c.desired_state<>'disconnected' and not exists(select 1 from public.profiles p where p.id=c.user_id and p.status='ACTIVE' and not p.is_guest);
 update public.galaxy_labs_connections set
  lease_token=case when lease_until is null or lease_until<clock_timestamp() then gen_random_uuid() else lease_token end,
  lease_until=clock_timestamp()+interval '30 seconds'
  where slot between 1 and 2;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'slot',slot,'login',login,'encryptedPassword',encrypted_password,
  'accountType',account_type,'server',server,'expiresAt',expires_at,'desiredState',desired_state,'version',version,'leaseToken',lease_token) order by slot),'[]'::jsonb) into v_jobs from public.galaxy_labs_connections;
 return jsonb_build_object('jobs',v_jobs,'pollAfter',5,'serverNow',clock_timestamp());
end;$$;


create or replace function public.report_galaxy_lab(p_id uuid,p_version bigint,p_lease_token uuid,p_status text,p_message_code text,p_heartbeat jsonb default null,p_credentials_removed boolean default false) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections; v_runtime_ok boolean; v_has_counts boolean;
begin
 perform public.expire_galaxy_labs();
 select * into v_row from public.galaxy_labs_connections where id=p_id for update;
 if found and v_row.desired_state='active' and v_row.expires_at is not null and v_row.expires_at<=clock_timestamp() then
  perform public.expire_galaxy_labs();return jsonb_build_object('accepted',false);end if;
 if not found or v_row.version<>p_version or v_row.lease_token is distinct from p_lease_token or v_row.lease_until is null or v_row.lease_until<clock_timestamp() then return jsonb_build_object('accepted',false);end if;
 if p_status is null or p_status not in ('provisioning','active','paused','error','reconnecting','disconnected') or p_message_code is null or p_message_code not in
  ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING') then return jsonb_build_object('accepted',false);end if;
 v_has_counts:=coalesce(jsonb_typeof(p_heartbeat->'positions')='number' and jsonb_typeof(p_heartbeat->'orders')='number'
  and (p_heartbeat->>'positions')::numeric between 0 and 10000 and (p_heartbeat->>'orders')::numeric between 0 and 10000,false);
 if p_status='disconnected' then
  if v_row.desired_state<>'disconnected' or p_credentials_removed is distinct from true or not v_has_counts or
   (p_heartbeat->>'positions')::numeric<>0 or (p_heartbeat->>'orders')::numeric<>0 then return jsonb_build_object('accepted',false);end if;
  -- Only the worker can release the physical slot after stopping and removing its credentials.
  perform pg_advisory_xact_lock(20261203,2);
  delete from public.galaxy_labs_connections where id=v_row.id;
  return jsonb_build_object('accepted',true);
 end if;
 if v_row.desired_state='disconnected' and p_status in ('active','paused') then return jsonb_build_object('accepted',false);end if;
 v_runtime_ok:=coalesce(jsonb_typeof(p_heartbeat->'login')='string' and jsonb_typeof(p_heartbeat->'server')='string'
  and jsonb_typeof(p_heartbeat->'symbol')='string' and jsonb_typeof(p_heartbeat->'mode')='number'
  and jsonb_typeof(p_heartbeat->'period')='number' and jsonb_typeof(p_heartbeat->'commandVersion')='number'
  and p_heartbeat->>'login'=v_row.login and p_heartbeat->>'server'=v_row.server and p_heartbeat->>'mode'=case when v_row.account_type='real' then '2' else '0' end
  and p_heartbeat->>'symbol'='XAUUSD' and p_heartbeat->>'period'='5' and p_heartbeat->>'commandVersion'=v_row.version::text
  and p_heartbeat->'connected'='true'::jsonb and p_heartbeat->'initialized'='true'::jsonb
  and p_heartbeat->'terminalTradeAllowed'='true'::jsonb and p_heartbeat->'mqlTradeAllowed'='true'::jsonb
  and p_heartbeat->'accountTradeAllowed'='true'::jsonb and p_heartbeat->'accountExpertAllowed'='true'::jsonb and v_has_counts,false);
 if p_status in ('active','paused') and (not v_runtime_ok or v_row.desired_state<>p_status or
  p_heartbeat->'entryEnabled' is distinct from to_jsonb(p_status='active')) then return jsonb_build_object('accepted',false);end if;
 update public.galaxy_labs_connections set status=p_status,message_code=p_message_code,heartbeat=p_heartbeat,
  last_heartbeat_at=case when v_runtime_ok then clock_timestamp() else last_heartbeat_at end,updated_at=clock_timestamp()
  where id=v_row.id;
 return jsonb_build_object('accepted',true);
end;$$;


revoke all on function public.is_galaxy_labs_admin(),public.expire_galaxy_labs(),public.galaxy_lab_view(public.galaxy_labs_connections),public.get_galaxy_labs(),public.get_galaxy_labs_admin(),public.admin_disconnect_galaxy_lab(uuid),public.admin_set_galaxy_lab_expiry(uuid,integer),public.reserve_galaxy_lab(uuid,text,text,text),public.request_galaxy_lab_action(uuid,text),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.get_galaxy_labs(),public.get_galaxy_labs_admin(),public.admin_disconnect_galaxy_lab(uuid),public.admin_set_galaxy_lab_expiry(uuid,integer),public.request_galaxy_lab_action(uuid,text) to authenticated;
grant execute on function public.reserve_galaxy_lab(uuid,text,text,text),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) to service_role;
notify pgrst,'reload schema';
commit;

-- Galaxy Labs Analytics and connection notifications (2026-12-03).
begin;
-- Private, durable Labs telemetry. This never alters trading permissions or owner terminals.
create table if not exists public.galaxy_labs_analytics_accounts (
 connection_id uuid primary key,
 user_id uuid not null references public.profiles(id) on delete cascade,
 login text not null,account_type text not null,server text not null,
 created_at timestamptz not null,disconnected_at timestamptz,
 first_verified_at timestamptz,last_seen_at timestamptz,status text not null default 'pending',
 metrics jsonb,metrics_as_of bigint
);
create table if not exists public.galaxy_labs_analytics_daily (
 connection_id uuid not null references public.galaxy_labs_analytics_accounts(connection_id) on delete cascade,
 day date not null,metrics jsonb not null,as_of bigint not null,primary key(connection_id,day)
);
create table if not exists public.galaxy_labs_analytics_activity (
 id bigint generated always as identity primary key,
 connection_id uuid not null references public.galaxy_labs_analytics_accounts(connection_id) on delete cascade,
 state text not null check(state in ('active','paused')),
 started_at timestamptz not null,last_seen_at timestamptz not null,ended_at timestamptz
);
create index if not exists galaxy_labs_analytics_activity_lookup on public.galaxy_labs_analytics_activity(connection_id,started_at desc);
create table if not exists public.galaxy_labs_analytics_events (
 id bigint generated always as identity primary key,
 connection_id uuid not null references public.galaxy_labs_analytics_accounts(connection_id) on delete cascade,
 at timestamptz not null default clock_timestamp(),kind text not null,state text not null
);
create index if not exists galaxy_labs_analytics_events_lookup on public.galaxy_labs_analytics_events(connection_id,at desc);
alter table public.galaxy_labs_analytics_accounts enable row level security;
alter table public.galaxy_labs_analytics_daily enable row level security;
alter table public.galaxy_labs_analytics_activity enable row level security;
alter table public.galaxy_labs_analytics_events enable row level security;
revoke all on public.galaxy_labs_analytics_accounts,public.galaxy_labs_analytics_daily,public.galaxy_labs_analytics_activity,public.galaxy_labs_analytics_events from public,anon,authenticated;
grant all on public.galaxy_labs_analytics_accounts,public.galaxy_labs_analytics_daily,public.galaxy_labs_analytics_activity,public.galaxy_labs_analytics_events to service_role;

create or replace function public.observe_galaxy_lab_activity(p_id uuid,p_state text,p_at timestamptz) returns void
language plpgsql security definer set search_path=public as $$
declare v_last public.galaxy_labs_analytics_activity;
begin
 select * into v_last from public.galaxy_labs_analytics_activity where connection_id=p_id order by started_at desc,id desc limit 1 for update;
 if found and v_last.ended_at is null and v_last.state=p_state and p_at-v_last.last_seen_at<=interval '30 seconds' then
  update public.galaxy_labs_analytics_activity set last_seen_at=greatest(last_seen_at,p_at) where id=v_last.id;
 else
  if v_last.id is not null and v_last.ended_at is null then
   update public.galaxy_labs_analytics_activity set ended_at=least(p_at,last_seen_at+interval '30 seconds') where id=v_last.id;
  end if;
  insert into public.galaxy_labs_analytics_activity(connection_id,state,started_at,last_seen_at) values(p_id,p_state,p_at,p_at);
  insert into public.galaxy_labs_analytics_events(connection_id,at,kind,state) values(p_id,p_at,'verified',p_state);
 end if;
end;$$;

create or replace function public.track_galaxy_lab_analytics() returns trigger
language plpgsql security definer set search_path=public,auth as $$
declare v_first timestamptz;v_count integer;v_kind text;v_now timestamptz:=clock_timestamp();
begin
 if tg_op='DELETE' then
  update public.galaxy_labs_analytics_accounts set disconnected_at=v_now,status='disconnected' where connection_id=old.id;
  update public.galaxy_labs_analytics_activity set ended_at=least(v_now,last_seen_at+interval '30 seconds') where connection_id=old.id and ended_at is null;
  insert into public.galaxy_labs_analytics_events(connection_id,at,kind,state) values(old.id,v_now,'disconnected','disconnected');
  return old;
 end if;
 insert into public.galaxy_labs_analytics_accounts(connection_id,user_id,login,account_type,server,created_at,status,last_seen_at)
 values(new.id,new.user_id,new.login,new.account_type,new.server,new.created_at,new.status,new.last_heartbeat_at)
 on conflict(connection_id) do update set status=excluded.status,last_seen_at=excluded.last_seen_at;
 if tg_op='INSERT' then
  insert into public.galaxy_labs_analytics_events(connection_id,at,kind,state) values(new.id,v_now,'reserved','pending');
 elsif old.desired_state is distinct from new.desired_state then
  v_kind:=case when new.desired_state='disconnected' then 'requested_disconnect'
   when new.desired_state='paused' and new.expires_at is not null and new.expires_at<=v_now then 'expired'
   when new.desired_state='paused' then 'requested_pause' else 'requested_resume' end;
  insert into public.galaxy_labs_analytics_events(connection_id,at,kind,state) values(new.id,v_now,v_kind,new.desired_state);
 end if;
 -- last_heartbeat_at is advanced only by the fenced runtime-proof validator.
 if new.status in ('active','paused') and new.last_heartbeat_at is not null
  and (tg_op='INSERT' or old.last_heartbeat_at is distinct from new.last_heartbeat_at)
  and new.last_heartbeat_at>=v_now-interval '30 seconds'
  and new.heartbeat->>'commandVersion'=new.version::text
  and new.heartbeat->>'login'=new.login and new.heartbeat->>'server'=new.server
  and new.heartbeat->'entryEnabled'=to_jsonb(new.status='active') then
  perform public.observe_galaxy_lab_activity(new.id,new.status,new.last_heartbeat_at);
  if new.status='active' then
   update public.galaxy_labs_analytics_accounts set first_verified_at=v_now
    where connection_id=new.id and first_verified_at is null returning first_verified_at into v_first;
   if v_first is not null then
    select count(*) into v_count from public.galaxy_labs_connections;
    insert into public.notifications(user_id,actor_id,type,title,body,resource_type,resource_id)
    select u.id,new.user_id,'GALAXY_LABS_CONNECTED','Galaxy Labs · cuenta conectada',
     coalesce(nullif(p.username,''),nullif(p.name,''),'Miembro Galaxy')||' conectó la cuenta '||new.login||' ('||upper(new.account_type)||'). Bot verificado en XAUUSD / M5. Cupos disponibles: '||greatest(0,2-v_count)::text||' de 2.',
     'GalaxyLabs',new.id
    from auth.users u join public.profiles admin on admin.id=u.id join public.profiles p on p.id=new.user_id
    where lower(u.email)='elkin56ty@gmail.com' and admin.status='ACTIVE' and not admin.is_guest;
   end if;
  end if;
 end if;
 return new;
end;$$;
drop trigger if exists galaxy_labs_analytics_tracking on public.galaxy_labs_connections;
create trigger galaxy_labs_analytics_tracking after insert or update or delete on public.galaxy_labs_connections for each row execute function public.track_galaxy_lab_analytics();
-- Backfill metadata only; no invented activity or retroactive success notification.
insert into public.galaxy_labs_analytics_accounts(connection_id,user_id,login,account_type,server,created_at,status,last_seen_at)
 select id,user_id,login,account_type,server,created_at,status,last_heartbeat_at from public.galaxy_labs_connections on conflict(connection_id) do nothing;

-- Preserve all pre-existing notification categories and their delivery semantics.
create or replace function public.queue_notification_push() returns trigger
language plpgsql security definer set search_path=public as $$
begin
 if new.type in ('DIRECT_MESSAGE','MEETING_AVAILABLE','MEETING_INVITE','MEETING_ADMITTED','GALAXY_LABS_CONNECTED') then
  insert into public.push_delivery_jobs(notification_id,subscription_id)
   select new.id,s.id from public.push_subscriptions s join public.profiles p on p.id=s.user_id
   where s.user_id=new.user_id and p.status='ACTIVE' and not p.is_guest on conflict do nothing;
  perform public.dispatch_pending_push();
 end if;
 return new;
end;$$;

-- Enrich leased jobs without changing the existing allocation/expiry validator.
do $$begin
 if to_regprocedure('public.claim_galaxy_lab_jobs_before_analytics()') is null then
  alter function public.claim_galaxy_lab_jobs() rename to claim_galaxy_lab_jobs_before_analytics;
 end if;
end;$$;
create or replace function public.claim_galaxy_lab_jobs() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_result jsonb;v_jobs jsonb;
begin
 v_result:=public.claim_galaxy_lab_jobs_before_analytics();
 select coalesce(jsonb_agg(j.value||jsonb_build_object('createdAt',c.created_at) order by c.slot),'[]'::jsonb) into v_jobs
  from jsonb_array_elements(v_result->'jobs') j join public.galaxy_labs_connections c on c.id=(j.value->>'id')::uuid;
 return v_result||jsonb_build_object('jobs',v_jobs);
end;$$;

create or replace function public.valid_galaxy_lab_statistics(p_value jsonb) returns boolean
language plpgsql immutable set search_path=public as $$
declare v_key text;
begin
 if jsonb_typeof(p_value) is distinct from 'object' then return false;end if;
 foreach v_key in array array['netProfit','grossProfit','grossLoss','commission','swap','fees'] loop
  if jsonb_typeof(p_value->v_key) is distinct from 'number' or abs((p_value->>v_key)::numeric)>1e12 then return false;end if;
 end loop;
 foreach v_key in array array['closedTrades','winningTrades','losingTrades','breakevenTrades'] loop
  if jsonb_typeof(p_value->v_key) is distinct from 'number' or (p_value->>v_key)::numeric not between 0 and 10000000
   or trunc((p_value->>v_key)::numeric)<>(p_value->>v_key)::numeric then return false;end if;
 end loop;
 return (p_value->>'grossProfit')::numeric>=0 and (p_value->>'grossLoss')::numeric>=0
  and (p_value->>'closedTrades')::numeric=(p_value->>'winningTrades')::numeric+(p_value->>'losingTrades')::numeric+(p_value->>'breakevenTrades')::numeric
  and abs((p_value->>'netProfit')::numeric-((p_value->>'grossProfit')::numeric-(p_value->>'grossLoss')::numeric+(p_value->>'commission')::numeric+(p_value->>'swap')::numeric+(p_value->>'fees')::numeric))<=0.0001;
exception when others then return false;
end;$$;

create or replace function public.ingest_galaxy_lab_analytics(p_id uuid,p_version bigint,p_lease_token uuid,p_heartbeat jsonb,p_analytics jsonb) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections;v_archive public.galaxy_labs_analytics_accounts;v_day jsonb;v_key text;
 v_as_of bigint;v_since bigint;v_now bigint:=floor(extract(epoch from clock_timestamp()));v_date date;v_last date;v_clean jsonb;v_daily jsonb:='[]'::jsonb;
 v_stats text[]:=array['netProfit','grossProfit','grossLoss','commission','swap','fees','closedTrades','winningTrades','losingTrades','breakevenTrades'];
begin
 select * into v_row from public.galaxy_labs_connections where id=p_id for update;
 if not found or v_row.version<>p_version or v_row.lease_token is distinct from p_lease_token or v_row.lease_until is null or v_row.lease_until<clock_timestamp()
  then return jsonb_build_object('accepted',false);end if;
 -- Independent telemetry uses the same identity/permission proof as operational success.
 if not coalesce(jsonb_typeof(p_heartbeat->'login')='string' and p_heartbeat->>'login'=v_row.login
  and p_heartbeat->>'server'=v_row.server and p_heartbeat->>'mode'=case when v_row.account_type='real' then '2' else '0' end
  and p_heartbeat->>'symbol'='XAUUSD' and p_heartbeat->>'period'='5' and p_heartbeat->>'commandVersion'=v_row.version::text
  and p_heartbeat->'connected'='true'::jsonb and p_heartbeat->'initialized'='true'::jsonb
  and p_heartbeat->'terminalTradeAllowed'='true'::jsonb and p_heartbeat->'mqlTradeAllowed'='true'::jsonb
  and p_heartbeat->'accountTradeAllowed'='true'::jsonb and p_heartbeat->'accountExpertAllowed'='true'::jsonb
  and jsonb_typeof(p_heartbeat->'entryEnabled')='boolean'
  and (v_row.desired_state='active' or p_heartbeat->'entryEnabled'='false'::jsonb),false) then return jsonb_build_object('accepted',false);end if;
 if jsonb_typeof(p_analytics) is distinct from 'object' or p_analytics->'schemaVersion' is distinct from '1'::jsonb or p_analytics->>'dayBasis' is distinct from 'broker'
  or coalesce(p_analytics->>'currency','')!~'^[A-Z][A-Z0-9]{2,7}$' or not public.valid_galaxy_lab_statistics(p_analytics)
  or jsonb_typeof(p_analytics->'daily') is distinct from 'array' then return jsonb_build_object('accepted',false);end if;
 foreach v_key in array array['asOf','since','currencyDigits','serverUtcOffsetSeconds','excludedMixedPositions'] loop
  if jsonb_typeof(p_analytics->v_key) is distinct from 'number' or trunc((p_analytics->>v_key)::numeric)<>(p_analytics->>v_key)::numeric then return jsonb_build_object('accepted',false);end if;
 end loop;
 if (p_analytics->>'currencyDigits')::numeric not between 0 and 8 or (p_analytics->>'serverUtcOffsetSeconds')::numeric not between -50400 and 50400
  or (p_analytics->>'excludedMixedPositions')::numeric not between 0 and 10000000 then return jsonb_build_object('accepted',false);end if;
 foreach v_key in array array['balance','equity','floatingBot'] loop
  if jsonb_typeof(p_analytics->v_key) is distinct from 'number' or abs((p_analytics->>v_key)::numeric)>1e12 then return jsonb_build_object('accepted',false);end if;
 end loop;
 v_as_of:=(p_analytics->>'asOf')::bigint;v_since:=(p_analytics->>'since')::bigint;
 if v_as_of<v_now-90 or v_as_of>v_now+10 or v_since<>floor(extract(epoch from v_row.created_at)) or v_since>v_as_of or jsonb_array_length(p_analytics->'daily')>92 then return jsonb_build_object('accepted',false);end if;
 v_last:=((to_timestamp(v_as_of) at time zone 'UTC')+(p_analytics->>'serverUtcOffsetSeconds')::integer*interval '1 second')::date;
 if (select count(distinct d->>'date') from jsonb_array_elements(p_analytics->'daily') d)<>jsonb_array_length(p_analytics->'daily') then return jsonb_build_object('accepted',false);end if;
 for v_day in select value from jsonb_array_elements(p_analytics->'daily') loop
  if not public.valid_galaxy_lab_statistics(v_day) or coalesce(v_day->>'date','')!~'^\d{4}-\d{2}-\d{2}$' then return jsonb_build_object('accepted',false);end if;
  v_date:=(v_day->>'date')::date;
  if v_date>v_last or v_date<v_last-91 or to_char(v_date,'YYYY-MM-DD')<>v_day->>'date'
   or (v_day->>'closedTrades')::numeric>(p_analytics->>'closedTrades')::numeric then return jsonb_build_object('accepted',false);end if;
  select jsonb_object_agg(key,value) into v_clean from jsonb_each(v_day) where key=any(v_stats||array['date']);
  v_daily:=v_daily||jsonb_build_array(v_clean);
 end loop;
 select jsonb_object_agg(key,value) into v_clean from jsonb_each(p_analytics) where key=any(v_stats||array['schemaVersion','asOf','since','currency','currencyDigits','dayBasis','serverUtcOffsetSeconds','balance','equity','floatingBot','excludedMixedPositions']);
 select * into v_archive from public.galaxy_labs_analytics_accounts where connection_id=p_id for update;
 if v_archive.metrics is not null and v_archive.metrics->>'currency' is distinct from v_clean->>'currency' then return jsonb_build_object('accepted',false);end if;
 if v_archive.metrics_as_of is not null and v_archive.metrics_as_of>=v_as_of then
  return jsonb_build_object('accepted',v_archive.metrics_as_of=v_as_of and v_archive.metrics=v_clean and not exists(
   select 1 from jsonb_array_elements(v_daily) d left join public.galaxy_labs_analytics_daily saved on saved.connection_id=p_id and saved.day=(d->>'date')::date where saved.metrics is distinct from d));
 end if;
 update public.galaxy_labs_analytics_accounts set metrics=v_clean,metrics_as_of=v_as_of where connection_id=p_id;
 for v_day in select value from jsonb_array_elements(v_daily) loop
  insert into public.galaxy_labs_analytics_daily(connection_id,day,metrics,as_of) values(p_id,(v_day->>'date')::date,v_day,v_as_of)
   on conflict(connection_id,day) do update set metrics=excluded.metrics,as_of=excluded.as_of where public.galaxy_labs_analytics_daily.as_of<excluded.as_of;
 end loop;
 return jsonb_build_object('accepted',true);
exception when invalid_text_representation or numeric_value_out_of_range or datetime_field_overflow then return jsonb_build_object('accepted',false);
end;$$;

create or replace function public.get_galaxy_labs_analytics(p_period_days integer default 30) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_rows jsonb;v_now timestamptz:=clock_timestamp();v_start timestamptz;
begin
 if not public.is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 if p_period_days is null or p_period_days not in (0,7,30,90) then raise exception 'INVALID_REQUEST' using errcode='P0001';end if;
 v_start:=case when p_period_days=0 then '-infinity'::timestamptz else v_now-make_interval(days=>p_period_days) end;
 with intervals as (
  select a.connection_id,a.state,greatest(a.started_at,v_start) as from_at,
   least(coalesce(a.ended_at,a.last_seen_at+interval '30 seconds'),v_now) as to_at
  from public.galaxy_labs_analytics_activity a
  where a.started_at<=v_now and coalesce(a.ended_at,a.last_seen_at+interval '30 seconds')>=v_start
 ), times as (
  select connection_id,coalesce(sum(greatest(0,extract(epoch from to_at-from_at))) filter(where state='active'),0) as active_seconds,
   coalesce(sum(greatest(0,extract(epoch from to_at-from_at))) filter(where state='paused'),0) as paused_seconds
  from intervals group by connection_id
 ) select coalesce(jsonb_agg(jsonb_build_object(
  'connectionId',a.connection_id,'userId',a.user_id,'name',p.name,'username',p.username,'email',u.email,
  'login',a.login,'accountType',a.account_type,'server',a.server,'createdAt',a.created_at,'disconnectedAt',a.disconnected_at,
  'status',case when a.disconnected_at is not null then 'disconnected' when c.id is not null then public.galaxy_lab_view(c)->>'status' else a.status end,
  'lastSeenAt',a.last_seen_at,'metrics',a.metrics,
  'daily',coalesce((select jsonb_agg(d.metrics order by d.day) from public.galaxy_labs_analytics_daily d where d.connection_id=a.connection_id and (p_period_days=0 or d.day>=(((v_now at time zone 'UTC')+coalesce((a.metrics->>'serverUtcOffsetSeconds')::integer,0)*interval '1 second')::date-(p_period_days-1)))),'[]'::jsonb),
  'activeSeconds',coalesce(t.active_seconds,0),'pausedSeconds',coalesce(t.paused_seconds,0),
  'unobservedSeconds',greatest(0,extract(epoch from least(coalesce(a.disconnected_at,v_now),v_now)-greatest(a.created_at,v_start))-coalesce(t.active_seconds,0)-coalesce(t.paused_seconds,0)),
  'activity',coalesce((select jsonb_agg(jsonb_build_object('state',i.state,'from',i.from_at,'to',i.to_at) order by i.from_at) from (select * from intervals where connection_id=a.connection_id and to_at>=from_at order by from_at desc limit 500) i),'[]'::jsonb),
  'activityTruncated',(select count(*)>500 from intervals where connection_id=a.connection_id),
  'events',coalesce((select jsonb_agg(jsonb_build_object('at',e.at,'kind',e.kind,'state',e.state) order by e.at) from (select * from public.galaxy_labs_analytics_events where connection_id=a.connection_id and at>=v_start order by at desc,id desc limit 200) e),'[]'::jsonb),
  'eventsTruncated',(select count(*)>200 from public.galaxy_labs_analytics_events where connection_id=a.connection_id and at>=v_start)
 ) order by a.created_at desc),'[]'::jsonb) into v_rows
 from public.galaxy_labs_analytics_accounts a join public.profiles p on p.id=a.user_id join auth.users u on u.id=a.user_id
 left join public.galaxy_labs_connections c on c.id=a.connection_id left join times t on t.connection_id=a.connection_id;
 return jsonb_build_object('canAdmin',true,'serverNow',v_now,'periodDays',p_period_days,'accounts',v_rows);
end;$$;

revoke all on function public.observe_galaxy_lab_activity(uuid,text,timestamptz),public.track_galaxy_lab_analytics(),public.queue_notification_push(),public.claim_galaxy_lab_jobs_before_analytics(),public.claim_galaxy_lab_jobs(),public.valid_galaxy_lab_statistics(jsonb),public.ingest_galaxy_lab_analytics(uuid,bigint,uuid,jsonb,jsonb),public.get_galaxy_labs_analytics(integer) from public,anon,authenticated;
grant execute on function public.claim_galaxy_lab_jobs(),public.ingest_galaxy_lab_analytics(uuid,bigint,uuid,jsonb,jsonb) to service_role;
grant execute on function public.get_galaxy_labs_analytics(integer) to authenticated;
notify pgrst,'reload schema';

commit;

-- Galaxy Labs member analytics and animated laboratory (2026-12-03).
begin;

-- Galaxy Labs member analytics: own data only; administration remains owner-only.
create or replace function public.get_my_galaxy_labs_analytics(p_period_days integer default 30) returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_rows jsonb;v_now timestamptz:=clock_timestamp();v_start timestamptz;v_user uuid;
begin
 v_user:=public.require_registered_member();
 if p_period_days is null or p_period_days not in (0,7,30,90) then raise exception 'INVALID_REQUEST' using errcode='P0001';end if;
 v_start:=case when p_period_days=0 then '-infinity'::timestamptz else v_now-make_interval(days=>p_period_days) end;
 with intervals as (
  select a.connection_id,a.state,greatest(a.started_at,v_start) as from_at,
   least(coalesce(a.ended_at,a.last_seen_at+interval '30 seconds'),v_now) as to_at
  from public.galaxy_labs_analytics_activity a
  where exists(select 1 from public.galaxy_labs_analytics_accounts own where own.connection_id=a.connection_id and own.user_id=v_user) and a.started_at<=v_now and coalesce(a.ended_at,a.last_seen_at+interval '30 seconds')>=v_start
 ), times as (
  select connection_id,coalesce(sum(greatest(0,extract(epoch from to_at-from_at))) filter(where state='active'),0) as active_seconds,
   coalesce(sum(greatest(0,extract(epoch from to_at-from_at))) filter(where state='paused'),0) as paused_seconds
  from intervals group by connection_id
 ) select coalesce(jsonb_agg(jsonb_build_object(
  'connectionId',a.connection_id,'userId',a.user_id,'name',p.name,'username',p.username,'email',u.email,
  'login',a.login,'accountType',a.account_type,'server',a.server,'createdAt',a.created_at,'disconnectedAt',a.disconnected_at,
  'status',case when a.disconnected_at is not null then 'disconnected' when c.id is not null then public.galaxy_lab_view(c)->>'status' else a.status end,
  'lastSeenAt',a.last_seen_at,'metrics',a.metrics,
  'daily',coalesce((select jsonb_agg(d.metrics order by d.day) from public.galaxy_labs_analytics_daily d where d.connection_id=a.connection_id and (p_period_days=0 or d.day>=(((v_now at time zone 'UTC')+coalesce((a.metrics->>'serverUtcOffsetSeconds')::integer,0)*interval '1 second')::date-(p_period_days-1)))),'[]'::jsonb),
  'activeSeconds',coalesce(t.active_seconds,0),'pausedSeconds',coalesce(t.paused_seconds,0),
  'unobservedSeconds',greatest(0,extract(epoch from least(coalesce(a.disconnected_at,v_now),v_now)-greatest(a.created_at,v_start))-coalesce(t.active_seconds,0)-coalesce(t.paused_seconds,0)),
  'activity',coalesce((select jsonb_agg(jsonb_build_object('state',i.state,'from',i.from_at,'to',i.to_at) order by i.from_at) from (select * from intervals where connection_id=a.connection_id and to_at>=from_at order by from_at desc limit 500) i),'[]'::jsonb),
  'activityTruncated',(select count(*)>500 from intervals where connection_id=a.connection_id),
  'events',coalesce((select jsonb_agg(jsonb_build_object('at',e.at,'kind',e.kind,'state',e.state) order by e.at) from (select * from public.galaxy_labs_analytics_events where connection_id=a.connection_id and at>=v_start order by at desc,id desc limit 200) e),'[]'::jsonb),
  'eventsTruncated',(select count(*)>200 from public.galaxy_labs_analytics_events where connection_id=a.connection_id and at>=v_start)
 ) order by a.created_at desc),'[]'::jsonb) into v_rows
 from public.galaxy_labs_analytics_accounts a join public.profiles p on p.id=a.user_id join auth.users u on u.id=a.user_id
 left join public.galaxy_labs_connections c on c.id=a.connection_id left join times t on t.connection_id=a.connection_id where a.user_id=v_user;
 return jsonb_build_object('canAdmin',false,'canViewOwn',true,'userId',v_user,'serverNow',v_now,'periodDays',p_period_days,'accounts',v_rows);
end;$$;

revoke all on function public.get_my_galaxy_labs_analytics(integer) from public,anon,authenticated;
grant execute on function public.get_my_galaxy_labs_analytics(integer) to authenticated;
notify pgrst,'reload schema';

commit;



-- Galaxy Labs configurable capacity and seven-slot admission (2026-12-04).
begin;

-- Galaxy Labs: configurable admission, seven isolated community slots maximum.
-- Existing capacity stays unchanged (two on first application); activation is a separate operator step.
alter table public.galaxy_labs_runtime add column if not exists capacity integer not null default 2;
alter table public.galaxy_labs_runtime drop constraint if exists galaxy_labs_runtime_capacity_check;
alter table public.galaxy_labs_runtime add constraint galaxy_labs_runtime_capacity_check check(capacity between 2 and 7);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_slot_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_slot_check check(slot between 1 and 7);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_message_code_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_message_code_check check(message_code in
 ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING','RESOURCE_BUSY'));

create or replace function public.galaxy_labs_capacity() returns integer
language sql stable security definer set search_path=public as $$
 select coalesce((select capacity from public.galaxy_labs_runtime where id),2);
$$;

-- The allocation lock also fences capacity changes, including direct operator UPDATEs.
create or replace function public.guard_galaxy_labs_capacity() returns trigger
language plpgsql security definer set search_path=public as $$
begin
 perform pg_advisory_xact_lock(20261203,2);
 if new.capacity<coalesce((select max(slot) from public.galaxy_labs_connections),0)
  or new.capacity<(select count(*) from public.galaxy_labs_connections) then
  raise exception 'CAPACITY_IN_USE' using errcode='P0001';
 end if;
 return new;
end;$$;
drop trigger if exists galaxy_labs_capacity_guard on public.galaxy_labs_runtime;
create trigger galaxy_labs_capacity_guard before update of capacity on public.galaxy_labs_runtime for each row execute function public.guard_galaxy_labs_capacity();

create or replace function public.guard_galaxy_lab_slot_capacity() returns trigger
language plpgsql security definer set search_path=public as $$
declare v_capacity integer;
begin
 perform pg_advisory_xact_lock(20261203,2);
 select capacity into v_capacity from public.galaxy_labs_runtime where id for share;
 if v_capacity is null or new.slot>v_capacity then raise exception 'CAPACITY_FULL' using errcode='P0001';end if;
 return new;
end;$$;
drop trigger if exists galaxy_labs_slot_capacity_guard on public.galaxy_labs_connections;
create trigger galaxy_labs_slot_capacity_guard before insert or update of slot on public.galaxy_labs_connections for each row execute function public.guard_galaxy_lab_slot_capacity();

-- This is an operator RPC, never a browser setting. Shrinking never drains a live account.
create or replace function public.set_galaxy_labs_capacity(p_capacity integer) returns jsonb
language plpgsql security definer set search_path=public as $$
begin
 if p_capacity is null or p_capacity not between 2 and 7 then raise exception 'INVALID_CAPACITY' using errcode='P0001';end if;
 perform pg_advisory_xact_lock(20261203,2);
 update public.galaxy_labs_runtime set capacity=p_capacity where id;
 if not found then raise exception 'SERVICE_UNAVAILABLE' using errcode='P0001';end if;
 return jsonb_build_object('capacity',p_capacity,'occupied',(select count(*) from public.galaxy_labs_connections));
end;$$;

create or replace function public.get_galaxy_labs() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member(); v_count integer; v_capacity integer; v_row public.galaxy_labs_connections;
begin
 perform public.expire_galaxy_labs();
 select r.capacity,(select count(*) from public.galaxy_labs_connections) into v_capacity,v_count from public.galaxy_labs_runtime r where id;
 if not found then raise exception 'SERVICE_UNAVAILABLE' using errcode='P0001';end if;
 select * into v_row from public.galaxy_labs_connections where user_id=v_user;
 return jsonb_build_object('capacity',v_capacity,'occupied',v_count,'available',greatest(0,v_capacity-v_count),
  'workerOnline',coalesce((select worker_seen_at>=clock_timestamp()-interval '45 seconds' from public.galaxy_labs_runtime where id),false),
  'canAdmin',public.is_galaxy_labs_admin(),'serverNow',clock_timestamp(),
  'connection',case when v_row.id is null then null else public.galaxy_lab_view(v_row) end);
end;$$;

create or replace function public.reserve_galaxy_lab(p_user uuid,p_login text,p_encrypted_password text,p_account_type text default 'demo') returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_slot smallint; v_capacity integer; v_row public.galaxy_labs_connections; v_attempt public.galaxy_labs_attempts;
begin
 if p_account_type is null or p_account_type not in ('demo','real') then raise exception 'INVALID_REQUEST' using errcode='P0001';end if;
 if not exists(select 1 from public.profiles where id=p_user and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 if not exists(select 1 from public.galaxy_labs_protected_accounts) then raise exception 'SERVICE_UNAVAILABLE' using errcode='P0001';end if;
 if p_login is null or p_login !~ '^[1-9][0-9]{0,17}$' or exists(select 1 from public.galaxy_labs_protected_accounts where login=p_login) then raise exception 'INVALID_LOGIN' using errcode='P0001';end if;
 if p_encrypted_password is null or char_length(p_encrypted_password) not between 64 and 2048 or p_encrypted_password !~ '^[A-Za-z0-9+/]+={0,2}$' then raise exception 'INVALID_PASSWORD' using errcode='P0001';end if;
 -- Covers the global count, slot choice, member/account uniqueness and insertion in one transaction.
 perform pg_advisory_xact_lock(20261203,2);
 if exists(select 1 from public.galaxy_labs_connections where user_id=p_user) then raise exception 'CONNECTION_EXISTS' using errcode='P0001';end if;
 if exists(select 1 from public.galaxy_labs_connections where login=p_login) then raise exception 'ACCOUNT_ALREADY_CONNECTED' using errcode='P0001';end if;
 if not exists(select 1 from public.galaxy_labs_runtime where id and worker_seen_at>=clock_timestamp()-interval '45 seconds') then raise exception 'WORKER_OFFLINE' using errcode='P0001';end if;
 select capacity into v_capacity from public.galaxy_labs_runtime where id for share;
 select candidate::smallint into v_slot from generate_series(1,v_capacity) candidate where not exists(select 1 from public.galaxy_labs_connections where slot=candidate) order by candidate limit 1;
 if v_slot is null then raise exception 'CAPACITY_FULL' using errcode='P0001';end if;
 insert into public.galaxy_labs_attempts(user_id) values(p_user) on conflict(user_id) do nothing;
 select * into v_attempt from public.galaxy_labs_attempts where user_id=p_user for update;
 if v_attempt.window_started_at<clock_timestamp()-interval '10 minutes' then
  update public.galaxy_labs_attempts set attempts=0,window_started_at=clock_timestamp() where user_id=p_user;
 elsif v_attempt.attempts>=6 then raise exception 'RATE_LIMITED' using errcode='P0001';end if;
 update public.galaxy_labs_attempts set attempts=attempts+1 where user_id=p_user;
 insert into public.galaxy_labs_connections(user_id,slot,login,encrypted_password,account_type,server) values(p_user,v_slot,p_login,p_encrypted_password,p_account_type,case when p_account_type='real' then 'DerivSVG-Server' else 'Deriv-Demo' end) returning * into v_row;
 return jsonb_build_object('id',v_row.id,'slot',v_row.slot);
end;$$;

create or replace function public.claim_galaxy_lab_jobs_before_analytics() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_jobs jsonb;
begin
 perform pg_advisory_xact_lock(20261203,2);
 perform public.expire_galaxy_labs();
 update public.galaxy_labs_runtime set worker_seen_at=clock_timestamp() where id;
 -- Revoked community access never leaves a new-entry authorization running.
 update public.galaxy_labs_connections c set desired_state='disconnected',status='disconnecting',message_code='DISCONNECTING',
  version=version+1,lease_token=null,lease_until=null,updated_at=clock_timestamp()
  where c.desired_state<>'disconnected' and not exists(select 1 from public.profiles p where p.id=c.user_id and p.status='ACTIVE' and not p.is_guest);
 update public.galaxy_labs_connections set
  lease_token=case when lease_until is null or lease_until<clock_timestamp() then gen_random_uuid() else lease_token end,
  lease_until=clock_timestamp()+interval '30 seconds'
  where slot between 1 and 7;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'slot',slot,'login',login,'encryptedPassword',encrypted_password,
  'accountType',account_type,'server',server,'expiresAt',expires_at,'desiredState',desired_state,'version',version,'leaseToken',lease_token) order by slot),'[]'::jsonb) into v_jobs from public.galaxy_labs_connections;
 return jsonb_build_object('jobs',v_jobs,'pollAfter',5,'serverNow',clock_timestamp(),'capacity',public.galaxy_labs_capacity());
end;$$;

create or replace function public.report_galaxy_lab(p_id uuid,p_version bigint,p_lease_token uuid,p_status text,p_message_code text,p_heartbeat jsonb default null,p_credentials_removed boolean default false) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections; v_runtime_ok boolean; v_has_counts boolean;
begin
 perform pg_advisory_xact_lock(20261203,2);
 perform public.expire_galaxy_labs();
 select * into v_row from public.galaxy_labs_connections where id=p_id for update;
 if found and v_row.desired_state='active' and v_row.expires_at is not null and v_row.expires_at<=clock_timestamp() then
  perform public.expire_galaxy_labs();return jsonb_build_object('accepted',false);end if;
 if not found or v_row.version<>p_version or v_row.lease_token is distinct from p_lease_token or v_row.lease_until is null or v_row.lease_until<clock_timestamp() then return jsonb_build_object('accepted',false);end if;
 if p_status is null or p_status not in ('provisioning','active','paused','error','reconnecting','disconnected') or p_message_code is null or p_message_code not in
  ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING','RESOURCE_BUSY') then return jsonb_build_object('accepted',false);end if;
 v_has_counts:=coalesce(jsonb_typeof(p_heartbeat->'positions')='number' and jsonb_typeof(p_heartbeat->'orders')='number'
  and (p_heartbeat->>'positions')::numeric between 0 and 10000 and (p_heartbeat->>'orders')::numeric between 0 and 10000,false);
 if p_status='disconnected' then
  if v_row.desired_state<>'disconnected' or p_credentials_removed is distinct from true or not v_has_counts or
   (p_heartbeat->>'positions')::numeric<>0 or (p_heartbeat->>'orders')::numeric<>0 then return jsonb_build_object('accepted',false);end if;
  -- Only the worker can release the physical slot after stopping and removing its credentials.
  perform pg_advisory_xact_lock(20261203,2);
  delete from public.galaxy_labs_connections where id=v_row.id;
  return jsonb_build_object('accepted',true);
 end if;
 if v_row.desired_state='disconnected' and p_status in ('active','paused') then return jsonb_build_object('accepted',false);end if;
 v_runtime_ok:=coalesce(jsonb_typeof(p_heartbeat->'login')='string' and jsonb_typeof(p_heartbeat->'server')='string'
  and jsonb_typeof(p_heartbeat->'symbol')='string' and jsonb_typeof(p_heartbeat->'mode')='number'
  and jsonb_typeof(p_heartbeat->'period')='number' and jsonb_typeof(p_heartbeat->'commandVersion')='number'
  and p_heartbeat->>'login'=v_row.login and p_heartbeat->>'server'=v_row.server and p_heartbeat->>'mode'=case when v_row.account_type='real' then '2' else '0' end
  and p_heartbeat->>'symbol'='XAUUSD' and p_heartbeat->>'period'='5' and p_heartbeat->>'commandVersion'=v_row.version::text
  and p_heartbeat->'connected'='true'::jsonb and p_heartbeat->'initialized'='true'::jsonb
  and p_heartbeat->'terminalTradeAllowed'='true'::jsonb and p_heartbeat->'mqlTradeAllowed'='true'::jsonb
  and p_heartbeat->'accountTradeAllowed'='true'::jsonb and p_heartbeat->'accountExpertAllowed'='true'::jsonb and v_has_counts,false);
 if p_status in ('active','paused') and (not v_runtime_ok or v_row.desired_state<>p_status or
  p_heartbeat->'entryEnabled' is distinct from to_jsonb(p_status='active')) then return jsonb_build_object('accepted',false);end if;
 update public.galaxy_labs_connections set status=p_status,message_code=p_message_code,heartbeat=p_heartbeat,
  last_heartbeat_at=case when v_runtime_ok then clock_timestamp() else last_heartbeat_at end,updated_at=clock_timestamp()
  where id=v_row.id;
 return jsonb_build_object('accepted',true);
end;$$;

create or replace function public.track_galaxy_lab_analytics() returns trigger
language plpgsql security definer set search_path=public,auth as $$
declare v_first timestamptz;v_count integer;v_capacity integer;v_kind text;v_now timestamptz:=clock_timestamp();
begin
 if tg_op='DELETE' then
  update public.galaxy_labs_analytics_accounts set disconnected_at=v_now,status='disconnected' where connection_id=old.id;
  update public.galaxy_labs_analytics_activity set ended_at=least(v_now,last_seen_at+interval '30 seconds') where connection_id=old.id and ended_at is null;
  insert into public.galaxy_labs_analytics_events(connection_id,at,kind,state) values(old.id,v_now,'disconnected','disconnected');
  return old;
 end if;
 insert into public.galaxy_labs_analytics_accounts(connection_id,user_id,login,account_type,server,created_at,status,last_seen_at)
 values(new.id,new.user_id,new.login,new.account_type,new.server,new.created_at,new.status,new.last_heartbeat_at)
 on conflict(connection_id) do update set status=excluded.status,last_seen_at=excluded.last_seen_at;
 if tg_op='INSERT' then
  insert into public.galaxy_labs_analytics_events(connection_id,at,kind,state) values(new.id,v_now,'reserved','pending');
 elsif old.desired_state is distinct from new.desired_state then
  v_kind:=case when new.desired_state='disconnected' then 'requested_disconnect'
   when new.desired_state='paused' and new.expires_at is not null and new.expires_at<=v_now then 'expired'
   when new.desired_state='paused' then 'requested_pause' else 'requested_resume' end;
  insert into public.galaxy_labs_analytics_events(connection_id,at,kind,state) values(new.id,v_now,v_kind,new.desired_state);
 end if;
 -- last_heartbeat_at is advanced only by the fenced runtime-proof validator.
 if new.status in ('active','paused') and new.last_heartbeat_at is not null
  and (tg_op='INSERT' or old.last_heartbeat_at is distinct from new.last_heartbeat_at)
  and new.last_heartbeat_at>=v_now-interval '30 seconds'
  and new.heartbeat->>'commandVersion'=new.version::text
  and new.heartbeat->>'login'=new.login and new.heartbeat->>'server'=new.server
  and new.heartbeat->'entryEnabled'=to_jsonb(new.status='active') then
  perform public.observe_galaxy_lab_activity(new.id,new.status,new.last_heartbeat_at);
  if new.status='active' then
   update public.galaxy_labs_analytics_accounts set first_verified_at=v_now
    where connection_id=new.id and first_verified_at is null returning first_verified_at into v_first;
   if v_first is not null then
    select count(*) into v_count from public.galaxy_labs_connections;
    v_capacity:=public.galaxy_labs_capacity();
    insert into public.notifications(user_id,actor_id,type,title,body,resource_type,resource_id)
    select u.id,new.user_id,'GALAXY_LABS_CONNECTED','Galaxy Labs · cuenta conectada',
     coalesce(nullif(p.username,''),nullif(p.name,''),'Miembro Galaxy')||' conectó la cuenta '||new.login||' ('||upper(new.account_type)||'). Bot verificado en XAUUSD / M5. Cupos disponibles: '||greatest(0,v_capacity-v_count)::text||' de '||v_capacity::text||'.',
     'GalaxyLabs',new.id
    from auth.users u join public.profiles admin on admin.id=u.id join public.profiles p on p.id=new.user_id
    where lower(u.email)='elkin56ty@gmail.com' and admin.status='ACTIVE' and not admin.is_guest;
   end if;
  end if;
 end if;
 return new;
end;$$;

revoke all on function public.galaxy_labs_capacity(),public.guard_galaxy_labs_capacity(),public.guard_galaxy_lab_slot_capacity(),public.set_galaxy_labs_capacity(integer),public.get_galaxy_labs(),public.reserve_galaxy_lab(uuid,text,text,text),public.claim_galaxy_lab_jobs_before_analytics(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean),public.track_galaxy_lab_analytics() from public,anon,authenticated;
grant execute on function public.get_galaxy_labs() to authenticated;
grant execute on function public.galaxy_labs_capacity(),public.set_galaxy_labs_capacity(integer),public.reserve_galaxy_lab(uuid,text,text,text),public.claim_galaxy_lab_jobs_before_analytics(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) to service_role;
notify pgrst,'reload schema';

commit;

-- Galaxy Labs slot state and account drill-down (2026-12-04).
begin;

-- Galaxy Labs: anonymous slot state and owner-only identity drill-down.
create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language sql stable security definer set search_path=public as $$
 select jsonb_build_object('id',p_row.id,'slot',p_row.slot,'login',p_row.login,'server',p_row.server,'accountType',p_row.account_type,
  'symbol',p_row.symbol,'timeframe',p_row.timeframe,'expiresAt',p_row.expires_at,'version',p_row.version,
  'accountExpired',p_row.expires_at is not null and p_row.expires_at<=clock_timestamp(),
  'status',case when p_row.desired_state='disconnected' then 'disconnecting'
   when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'reconnecting'
   else p_row.status end,'desiredState',p_row.desired_state,
  'messageCode',case when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'CONNECTION_LOST' else p_row.message_code end,
  'lastHeartbeatAt',p_row.last_heartbeat_at,'createdAt',p_row.created_at,
  'proof',case when p_row.heartbeat is null then null else (select jsonb_object_agg(key,value) from jsonb_each(p_row.heartbeat)
   where key in ('login','server','mode','symbol','period','commandVersion','positions','orders','initialized','connected','terminalTradeAllowed','mqlTradeAllowed','accountTradeAllowed','accountExpertAllowed','entryEnabled')) end);
$$;


create or replace function public.get_galaxy_labs() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=public.require_registered_member();v_capacity integer;v_count integer;v_worker boolean;v_connection jsonb;v_slots jsonb;v_now timestamptz:=clock_timestamp();
begin
 perform public.expire_galaxy_labs();
 with current_connections as materialized(select * from public.galaxy_labs_connections)
 select r.capacity,(select count(*) from current_connections),coalesce(r.worker_seen_at>=v_now-interval '45 seconds',false),
  (select public.galaxy_lab_view(c) from current_connections c where c.user_id=v_user),
  (select coalesce(jsonb_agg(jsonb_build_object('slot',s.number,'status',case
    when c.id is null then 'available'
    when c.desired_state='disconnected' then 'disconnecting'
    when c.status in ('active','paused') and (r.worker_seen_at is null or r.worker_seen_at<v_now-interval '45 seconds' or c.last_heartbeat_at is null or c.last_heartbeat_at<v_now-interval '30 seconds') then 'reconnecting'
    when c.status in ('active','paused') and c.status<>c.desired_state then 'provisioning'
    else c.status end) order by s.number),'[]'::jsonb)
   from generate_series(1,r.capacity) s(number) left join current_connections c on c.slot=s.number)
 into v_capacity,v_count,v_worker,v_connection,v_slots from public.galaxy_labs_runtime r where r.id;
 if v_capacity is null then raise exception 'SERVICE_UNAVAILABLE' using errcode='P0001';end if;
 return jsonb_build_object('capacity',v_capacity,'occupied',v_count,'available',v_capacity-v_count,'slots',v_slots,
  'workerOnline',v_worker,'canAdmin',public.is_galaxy_labs_admin(),'serverNow',v_now,'connection',v_connection);
end;$$;

revoke all on function public.galaxy_lab_view(public.galaxy_labs_connections),public.get_galaxy_labs() from public,anon,authenticated;
grant execute on function public.get_galaxy_labs() to authenticated;
notify pgrst,'reload schema';

commit;

-- Galaxy Labs credential correction (2026-12-04).
begin;
-- Failed, never-verified connections may correct their secret without changing identity.
-- Runtime applies the revision only after its own never-enabled/never-observed check.
alter table public.galaxy_labs_connections add column if not exists credentials_revision integer not null default 1;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_credentials_revision_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_credentials_revision_check check(credentials_revision>0);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_message_code_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_message_code_check check(message_code in
 ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING','RESOURCE_BUSY','CREDENTIALS_LOCKED'));

create or replace function public.replace_galaxy_lab_credentials(p_user uuid,p_connection_id uuid,p_encrypted_password text) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections;v_attempt public.galaxy_labs_attempts;
begin
 if not exists(select 1 from public.profiles where id=p_user and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED' using errcode='P0001';end if;
 if p_encrypted_password is null or char_length(p_encrypted_password) not between 64 and 2048 or p_encrypted_password!~'^[A-Za-z0-9+/]+={0,2}$' then raise exception 'INVALID_PASSWORD' using errcode='P0001';end if;
 perform pg_advisory_xact_lock(20261203,2);
 select * into v_row from public.galaxy_labs_connections where id=p_connection_id and user_id=p_user for update;
 if not found then raise exception 'CONNECTION_NOT_FOUND' using errcode='P0001';end if;
 if v_row.desired_state not in ('active','paused') or v_row.status<>'error' or v_row.message_code not in ('AUTH_FAILED','INITIALIZATION_FAILED')
  or v_row.last_heartbeat_at is not null or exists(select 1 from public.galaxy_labs_analytics_accounts where connection_id=v_row.id and first_verified_at is not null)
  or exists(select 1 from public.galaxy_labs_protected_accounts where login=v_row.login) then raise exception 'CREDENTIALS_LOCKED' using errcode='P0001';end if;
 insert into public.galaxy_labs_attempts(user_id) values(p_user) on conflict(user_id) do nothing;
 select * into v_attempt from public.galaxy_labs_attempts where user_id=p_user for update;
 if v_attempt.window_started_at<clock_timestamp()-interval '10 minutes' then
  update public.galaxy_labs_attempts set attempts=0,window_started_at=clock_timestamp() where user_id=p_user;
 elsif v_attempt.attempts>=6 then raise exception 'RATE_LIMITED' using errcode='P0001';end if;
 update public.galaxy_labs_attempts set attempts=attempts+1 where user_id=p_user;
 update public.galaxy_labs_connections set encrypted_password=p_encrypted_password,credentials_revision=credentials_revision+1,
  version=version+1,lease_token=null,lease_until=null,status='provisioning',message_code='QUEUED',updated_at=clock_timestamp()
  where id=v_row.id returning * into v_row;
 return jsonb_build_object('id',v_row.id,'version',v_row.version,'credentialsRevision',v_row.credentials_revision);
end;$$;

-- Keep the seven-slot lease allocator and its admission/expiry policy intact.
create or replace function public.claim_galaxy_lab_jobs() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_result jsonb;v_jobs jsonb;
begin
 v_result:=public.claim_galaxy_lab_jobs_before_analytics();
 select coalesce(jsonb_agg(j.value||jsonb_build_object('createdAt',c.created_at,'credentialsRevision',c.credentials_revision) order by c.slot),'[]'::jsonb) into v_jobs
  from jsonb_array_elements(v_result->'jobs') j join public.galaxy_labs_connections c on c.id=(j.value->>'id')::uuid;
 return v_result||jsonb_build_object('jobs',v_jobs);
end;$$;

create or replace function public.report_galaxy_lab(p_id uuid,p_version bigint,p_lease_token uuid,p_status text,p_message_code text,p_heartbeat jsonb default null,p_credentials_removed boolean default false) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections; v_runtime_ok boolean; v_has_counts boolean;
begin
 perform pg_advisory_xact_lock(20261203,2);
 perform public.expire_galaxy_labs();
 select * into v_row from public.galaxy_labs_connections where id=p_id for update;
 if found and v_row.desired_state='active' and v_row.expires_at is not null and v_row.expires_at<=clock_timestamp() then
  perform public.expire_galaxy_labs();return jsonb_build_object('accepted',false);end if;
 if not found or v_row.version<>p_version or v_row.lease_token is distinct from p_lease_token or v_row.lease_until is null or v_row.lease_until<clock_timestamp() then return jsonb_build_object('accepted',false);end if;
 if p_status is null or p_status not in ('provisioning','active','paused','error','reconnecting','disconnected') or p_message_code is null or p_message_code not in
  ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING','RESOURCE_BUSY','CREDENTIALS_LOCKED') then return jsonb_build_object('accepted',false);end if;
 v_has_counts:=coalesce(jsonb_typeof(p_heartbeat->'positions')='number' and jsonb_typeof(p_heartbeat->'orders')='number'
  and (p_heartbeat->>'positions')::numeric between 0 and 10000 and (p_heartbeat->>'orders')::numeric between 0 and 10000,false);
 if p_status='disconnected' then
  if v_row.desired_state<>'disconnected' or p_credentials_removed is distinct from true or not v_has_counts or
   (p_heartbeat->>'positions')::numeric<>0 or (p_heartbeat->>'orders')::numeric<>0 then return jsonb_build_object('accepted',false);end if;
  -- Only the worker can release the physical slot after stopping and removing its credentials.
  perform pg_advisory_xact_lock(20261203,2);
  delete from public.galaxy_labs_connections where id=v_row.id;
  return jsonb_build_object('accepted',true);
 end if;
 if v_row.desired_state='disconnected' and p_status in ('active','paused') then return jsonb_build_object('accepted',false);end if;
 v_runtime_ok:=coalesce(jsonb_typeof(p_heartbeat->'login')='string' and jsonb_typeof(p_heartbeat->'server')='string'
  and jsonb_typeof(p_heartbeat->'symbol')='string' and jsonb_typeof(p_heartbeat->'mode')='number'
  and jsonb_typeof(p_heartbeat->'period')='number' and jsonb_typeof(p_heartbeat->'commandVersion')='number'
  and p_heartbeat->>'login'=v_row.login and p_heartbeat->>'server'=v_row.server and p_heartbeat->>'mode'=case when v_row.account_type='real' then '2' else '0' end
  and p_heartbeat->>'symbol'='XAUUSD' and p_heartbeat->>'period'='5' and p_heartbeat->>'commandVersion'=v_row.version::text
  and p_heartbeat->'connected'='true'::jsonb and p_heartbeat->'initialized'='true'::jsonb
  and p_heartbeat->'terminalTradeAllowed'='true'::jsonb and p_heartbeat->'mqlTradeAllowed'='true'::jsonb
  and p_heartbeat->'accountTradeAllowed'='true'::jsonb and p_heartbeat->'accountExpertAllowed'='true'::jsonb and v_has_counts,false);
 if p_status in ('active','paused') and (not v_runtime_ok or v_row.desired_state<>p_status or
  p_heartbeat->'entryEnabled' is distinct from to_jsonb(p_status='active')) then return jsonb_build_object('accepted',false);end if;
 update public.galaxy_labs_connections set status=p_status,message_code=p_message_code,heartbeat=p_heartbeat,
  last_heartbeat_at=case when v_runtime_ok then clock_timestamp() else last_heartbeat_at end,updated_at=clock_timestamp()
  where id=v_row.id;
 return jsonb_build_object('accepted',true);
end;$$;


revoke all on function public.replace_galaxy_lab_credentials(uuid,uuid,text),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.replace_galaxy_lab_credentials(uuid,uuid,text),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) to service_role;
notify pgrst,'reload schema';

commit;

-- Galaxy Labs dynamic lot size (2026-12-04).
begin;
-- Per-connection requested volume; null keeps the original strategy calculation.
alter table public.galaxy_labs_connections add column if not exists lot_size numeric(18,8);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_lot_size_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_lot_size_check check(lot_size is null or lot_size>0 and lot_size<=1000000);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_message_code_check;
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_message_code_check check(message_code in
 ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING','RESOURCE_BUSY','CREDENTIALS_LOCKED','LOT_SIZE_INVALID','LOT_SIZE_UNSUPPORTED','UPDATING_BOT'));

create or replace function public.set_galaxy_lab_lot(p_connection_id uuid,p_lot_size numeric) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_user uuid:=public.require_registered_member();v_row public.galaxy_labs_connections;v_min numeric;v_max numeric;v_step numeric;
begin
 if p_lot_size is not null and (p_lot_size::text in ('NaN','Infinity','-Infinity') or p_lot_size<=0 or p_lot_size>1000000 or round(p_lot_size,8)<>p_lot_size) then raise exception 'INVALID_LOT_SIZE' using errcode='P0001';end if;
 perform pg_advisory_xact_lock(20261203,2);perform public.expire_galaxy_labs();
 select * into v_row from public.galaxy_labs_connections where id=p_connection_id and user_id=v_user for update;
 if not found then raise exception 'CONNECTION_NOT_FOUND' using errcode='P0001';end if;
 if v_row.desired_state not in ('active','paused') or not (v_row.status in ('active','paused') or v_row.status='error' and v_row.message_code='LOT_SIZE_INVALID') then raise exception 'INVALID_STATE' using errcode='P0001';end if;
 if v_row.last_heartbeat_at is null or v_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds' or not exists(select 1 from public.galaxy_labs_runtime where id and worker_seen_at>=clock_timestamp()-interval '45 seconds') then raise exception 'WORKER_OFFLINE' using errcode='P0001';end if;
 if v_row.heartbeat->'lotControlVersion' is distinct from '1'::jsonb then raise exception 'LOT_SIZE_UNSUPPORTED' using errcode='P0001';end if;
 if p_lot_size is not null then
  if jsonb_typeof(v_row.heartbeat->'volumeMin') is distinct from 'number' or jsonb_typeof(v_row.heartbeat->'volumeMax') is distinct from 'number' or jsonb_typeof(v_row.heartbeat->'volumeStep') is distinct from 'number' then raise exception 'LOT_SIZE_UNSUPPORTED' using errcode='P0001';end if;
  v_min:=(v_row.heartbeat->>'volumeMin')::numeric;v_max:=(v_row.heartbeat->>'volumeMax')::numeric;v_step:=(v_row.heartbeat->>'volumeStep')::numeric;
  if v_min<=0 or v_max<v_min or v_step<=0 then raise exception 'LOT_SIZE_UNSUPPORTED' using errcode='P0001';end if;
  if p_lot_size<v_min or p_lot_size>v_max or abs(p_lot_size/v_step-round(p_lot_size/v_step))>0.000001 then raise exception 'INVALID_LOT_SIZE' using errcode='P0001';end if;
 end if;
 if v_row.lot_size is distinct from p_lot_size then
  update public.galaxy_labs_connections set lot_size=p_lot_size,version=version+1,lease_token=null,lease_until=null,status='provisioning',message_code='PROVISIONING',updated_at=clock_timestamp() where id=v_row.id;
 end if;
 return public.get_galaxy_labs();
end;$$;

create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language sql stable security definer set search_path=public as $$
 select jsonb_build_object('id',p_row.id,'slot',p_row.slot,'login',p_row.login,'server',p_row.server,'accountType',p_row.account_type,
  'lotSize',p_row.lot_size,
  'lotSizeSupported',p_row.heartbeat->'lotControlVersion'='1'::jsonb,
  'volumeMin',p_row.heartbeat->'volumeMin','volumeMax',p_row.heartbeat->'volumeMax','volumeStep',p_row.heartbeat->'volumeStep',
  'lotSizeApplied',coalesce(p_row.heartbeat->'lotControlVersion'='1'::jsonb and p_row.heartbeat->'lotSizeValid'='true'::jsonb
    and p_row.heartbeat->>'commandVersion'=p_row.version::text and p_row.last_heartbeat_at>=clock_timestamp()-interval '30 seconds'
    and coalesce(p_row.heartbeat->'lotSize','null'::jsonb)=coalesce(to_jsonb(p_row.lot_size),'null'::jsonb),false),
  'symbol',p_row.symbol,'timeframe',p_row.timeframe,'expiresAt',p_row.expires_at,'version',p_row.version,
  'accountExpired',p_row.expires_at is not null and p_row.expires_at<=clock_timestamp(),
  'status',case when p_row.desired_state='disconnected' then 'disconnecting'
   when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'reconnecting'
   else p_row.status end,'desiredState',p_row.desired_state,
  'messageCode',case when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'CONNECTION_LOST' else p_row.message_code end,
  'lastHeartbeatAt',p_row.last_heartbeat_at,'createdAt',p_row.created_at,
  'proof',case when p_row.heartbeat is null then null else (select jsonb_object_agg(key,value) from jsonb_each(p_row.heartbeat)
   where key in ('login','server','mode','symbol','period','commandVersion','positions','orders','initialized','connected','terminalTradeAllowed','mqlTradeAllowed','accountTradeAllowed','accountExpertAllowed','entryEnabled','lotControlVersion','lotSize','lotSizeValid','volumeMin','volumeMax','volumeStep')) end);
$$;



create or replace function public.claim_galaxy_lab_jobs() returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_result jsonb;v_jobs jsonb;
begin
 v_result:=public.claim_galaxy_lab_jobs_before_analytics();
 select coalesce(jsonb_agg(j.value||jsonb_build_object('createdAt',c.created_at,'credentialsRevision',c.credentials_revision,'lotSize',c.lot_size) order by c.slot),'[]'::jsonb) into v_jobs
  from jsonb_array_elements(v_result->'jobs') j join public.galaxy_labs_connections c on c.id=(j.value->>'id')::uuid;
 return v_result||jsonb_build_object('jobs',v_jobs);
end;$$;

create or replace function public.report_galaxy_lab(p_id uuid,p_version bigint,p_lease_token uuid,p_status text,p_message_code text,p_heartbeat jsonb default null,p_credentials_removed boolean default false) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections; v_runtime_ok boolean; v_has_counts boolean;
begin
 perform pg_advisory_xact_lock(20261203,2);
 perform public.expire_galaxy_labs();
 select * into v_row from public.galaxy_labs_connections where id=p_id for update;
 if found and v_row.desired_state='active' and v_row.expires_at is not null and v_row.expires_at<=clock_timestamp() then
  perform public.expire_galaxy_labs();return jsonb_build_object('accepted',false);end if;
 if not found or v_row.version<>p_version or v_row.lease_token is distinct from p_lease_token or v_row.lease_until is null or v_row.lease_until<clock_timestamp() then return jsonb_build_object('accepted',false);end if;
 if p_status is null or p_status not in ('provisioning','active','paused','error','reconnecting','disconnected') or p_message_code is null or p_message_code not in
  ('QUEUED','PROVISIONING','ACTIVE','PAUSED','DISCONNECTING','AUTH_FAILED','ACCOUNT_NOT_DEMO','ACCOUNT_TYPE_MISMATCH','IDENTITY_MISMATCH','SYMBOL_UNAVAILABLE','TRADING_NOT_ALLOWED','INITIALIZATION_FAILED','WORKER_ERROR','CONNECTION_LOST','OPEN_POSITIONS','REMOVAL_PENDING','RESOURCE_BUSY','CREDENTIALS_LOCKED','LOT_SIZE_INVALID','LOT_SIZE_UNSUPPORTED','UPDATING_BOT') then return jsonb_build_object('accepted',false);end if;
 v_has_counts:=coalesce(jsonb_typeof(p_heartbeat->'positions')='number' and jsonb_typeof(p_heartbeat->'orders')='number'
  and (p_heartbeat->>'positions')::numeric between 0 and 10000 and (p_heartbeat->>'orders')::numeric between 0 and 10000,false);
 if p_status='disconnected' then
  if v_row.desired_state<>'disconnected' or p_credentials_removed is distinct from true or not v_has_counts or
   (p_heartbeat->>'positions')::numeric<>0 or (p_heartbeat->>'orders')::numeric<>0 then return jsonb_build_object('accepted',false);end if;
  -- Only the worker can release the physical slot after stopping and removing its credentials.
  perform pg_advisory_xact_lock(20261203,2);
  delete from public.galaxy_labs_connections where id=v_row.id;
  return jsonb_build_object('accepted',true);
 end if;
 if v_row.desired_state='disconnected' and p_status in ('active','paused') then return jsonb_build_object('accepted',false);end if;
 v_runtime_ok:=coalesce(jsonb_typeof(p_heartbeat->'login')='string' and jsonb_typeof(p_heartbeat->'server')='string'
  and jsonb_typeof(p_heartbeat->'symbol')='string' and jsonb_typeof(p_heartbeat->'mode')='number'
  and jsonb_typeof(p_heartbeat->'period')='number' and jsonb_typeof(p_heartbeat->'commandVersion')='number'
  and p_heartbeat->>'login'=v_row.login and p_heartbeat->>'server'=v_row.server and p_heartbeat->>'mode'=case when v_row.account_type='real' then '2' else '0' end
  and p_heartbeat->>'symbol'='XAUUSD' and p_heartbeat->>'period'='5' and p_heartbeat->>'commandVersion'=v_row.version::text
  and p_heartbeat->'connected'='true'::jsonb and p_heartbeat->'initialized'='true'::jsonb
  and p_heartbeat->'terminalTradeAllowed'='true'::jsonb and p_heartbeat->'mqlTradeAllowed'='true'::jsonb
  and p_heartbeat->'accountTradeAllowed'='true'::jsonb and p_heartbeat->'accountExpertAllowed'='true'::jsonb and v_has_counts,false);
 if p_status in ('active','paused') and (v_row.lot_size is not null or p_heartbeat ? 'lotControlVersion') and (
  p_heartbeat->'lotControlVersion' is distinct from '1'::jsonb or p_heartbeat->'lotSizeValid' is distinct from 'true'::jsonb
  or coalesce(p_heartbeat->'lotSize','null'::jsonb) is distinct from coalesce(to_jsonb(v_row.lot_size),'null'::jsonb)) then return jsonb_build_object('accepted',false);end if;
 if p_status in ('active','paused') and (not v_runtime_ok or v_row.desired_state<>p_status or
  p_heartbeat->'entryEnabled' is distinct from to_jsonb(p_status='active')) then return jsonb_build_object('accepted',false);end if;
 update public.galaxy_labs_connections set status=p_status,message_code=p_message_code,heartbeat=p_heartbeat,
  last_heartbeat_at=case when v_runtime_ok then clock_timestamp() else last_heartbeat_at end,updated_at=clock_timestamp()
  where id=v_row.id;
 return jsonb_build_object('accepted',true);
end;$$;



revoke all on function public.set_galaxy_lab_lot(uuid,numeric) from public,anon,authenticated;
grant execute on function public.set_galaxy_lab_lot(uuid,numeric) to authenticated;
revoke all on function public.galaxy_lab_view(public.galaxy_labs_connections),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) to service_role;
notify pgrst,'reload schema';

commit;

-- Galaxy Labs confirmed real USD risk policy (2026-12-04).
begin;
-- Publish only observed real-account risk policy; trading policy stays inside the EA.
create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language sql stable security definer set search_path=public as $$
 select jsonb_build_object('id',p_row.id,'slot',p_row.slot,'login',p_row.login,'server',p_row.server,'accountType',p_row.account_type,
  'riskPolicyVersion',p_row.heartbeat->'riskPolicyVersion','realUsdRiskPolicy',p_row.heartbeat->'realUsdRiskPolicy',
  'accountCurrency',p_row.heartbeat->'accountCurrency','realCapitalReady',p_row.heartbeat->'realCapitalReady',
  'lotSize',p_row.lot_size,
  'lotSizeSupported',p_row.heartbeat->'lotControlVersion'='1'::jsonb,
  'volumeMin',p_row.heartbeat->'volumeMin','volumeMax',p_row.heartbeat->'volumeMax','volumeStep',p_row.heartbeat->'volumeStep',
  'lotSizeApplied',coalesce(p_row.heartbeat->'lotControlVersion'='1'::jsonb and p_row.heartbeat->'lotSizeValid'='true'::jsonb
    and p_row.heartbeat->>'commandVersion'=p_row.version::text and p_row.last_heartbeat_at>=clock_timestamp()-interval '30 seconds'
    and coalesce(p_row.heartbeat->'lotSize','null'::jsonb)=coalesce(to_jsonb(p_row.lot_size),'null'::jsonb),false),
  'symbol',p_row.symbol,'timeframe',p_row.timeframe,'expiresAt',p_row.expires_at,'version',p_row.version,
  'accountExpired',p_row.expires_at is not null and p_row.expires_at<=clock_timestamp(),
  'status',case when p_row.desired_state='disconnected' then 'disconnecting'
   when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'reconnecting'
   else p_row.status end,'desiredState',p_row.desired_state,
  'messageCode',case when p_row.status in ('active','paused') and (p_row.last_heartbeat_at is null or p_row.last_heartbeat_at<clock_timestamp()-interval '30 seconds') then 'CONNECTION_LOST' else p_row.message_code end,
  'lastHeartbeatAt',p_row.last_heartbeat_at,'createdAt',p_row.created_at,
  'proof',case when p_row.heartbeat is null then null else (select jsonb_object_agg(key,value) from jsonb_each(p_row.heartbeat)
   where key in ('login','server','mode','symbol','period','commandVersion','positions','orders','initialized','connected','terminalTradeAllowed','mqlTradeAllowed','accountTradeAllowed','accountExpertAllowed','entryEnabled','lotControlVersion','lotSize','lotSizeValid','volumeMin','volumeMax','volumeStep','riskPolicyVersion','realUsdRiskPolicy','accountCurrency','realCapitalReady')) end);
$$;




revoke all on function public.galaxy_lab_view(public.galaxy_labs_connections) from public,anon,authenticated;
notify pgrst,'reload schema';

commit;

-- v1 is the legacy bot-only projection; v2 includes all account BUY/SELL deals.
create or replace function public.ingest_galaxy_lab_analytics(p_id uuid,p_version bigint,p_lease_token uuid,p_heartbeat jsonb,p_analytics jsonb) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_row public.galaxy_labs_connections;v_archive public.galaxy_labs_analytics_accounts;v_day jsonb;v_key text;
 v_as_of bigint;v_since bigint;v_now bigint:=floor(extract(epoch from clock_timestamp()));v_date date;v_last date;v_clean jsonb;v_daily jsonb:='[]'::jsonb;
 v_stats text[]:=array['netProfit','grossProfit','grossLoss','commission','swap','fees','closedTrades','winningTrades','losingTrades','breakevenTrades'];
begin
 select * into v_row from public.galaxy_labs_connections where id=p_id for update;
 if not found or v_row.version<>p_version or v_row.lease_token is distinct from p_lease_token or v_row.lease_until is null or v_row.lease_until<clock_timestamp()
  then return jsonb_build_object('accepted',false);end if;
 -- Independent telemetry uses the same identity/permission proof as operational success.
 if not coalesce(jsonb_typeof(p_heartbeat->'login')='string' and p_heartbeat->>'login'=v_row.login
  and p_heartbeat->>'server'=v_row.server and p_heartbeat->>'mode'=case when v_row.account_type='real' then '2' else '0' end
  and p_heartbeat->>'symbol'='XAUUSD' and p_heartbeat->>'period'='5' and p_heartbeat->>'commandVersion'=v_row.version::text
  and p_heartbeat->'connected'='true'::jsonb and p_heartbeat->'initialized'='true'::jsonb
  and p_heartbeat->'terminalTradeAllowed'='true'::jsonb and p_heartbeat->'mqlTradeAllowed'='true'::jsonb
  and p_heartbeat->'accountTradeAllowed'='true'::jsonb and p_heartbeat->'accountExpertAllowed'='true'::jsonb
  and jsonb_typeof(p_heartbeat->'entryEnabled')='boolean'
  and (v_row.desired_state='active' or p_heartbeat->'entryEnabled'='false'::jsonb),false) then return jsonb_build_object('accepted',false);end if;
 foreach v_key in array array['mode','period','commandVersion','positions','orders'] loop
  if jsonb_typeof(p_heartbeat->v_key) is distinct from 'number' or trunc((p_heartbeat->>v_key)::numeric)<>(p_heartbeat->>v_key)::numeric
   or (p_heartbeat->>v_key)::numeric<0 or (v_key in ('positions','orders') and (p_heartbeat->>v_key)::numeric>10000) then return jsonb_build_object('accepted',false);end if;
 end loop;
 if jsonb_typeof(p_analytics) is distinct from 'object' or coalesce(p_analytics->'schemaVersion','null'::jsonb) not in ('1'::jsonb,'2'::jsonb) or p_analytics->>'dayBasis' is distinct from 'broker'
  or coalesce(p_analytics->>'currency','')!~'^[A-Z][A-Z0-9]{2,7}$' or not public.valid_galaxy_lab_statistics(p_analytics)
  or jsonb_typeof(p_analytics->'daily') is distinct from 'array' then return jsonb_build_object('accepted',false);end if;
 foreach v_key in array array['asOf','since','currencyDigits','serverUtcOffsetSeconds','excludedMixedPositions'] loop
  if jsonb_typeof(p_analytics->v_key) is distinct from 'number' or trunc((p_analytics->>v_key)::numeric)<>(p_analytics->>v_key)::numeric then return jsonb_build_object('accepted',false);end if;
 end loop;
 if (p_analytics->>'currencyDigits')::numeric not between 0 and 8 or (p_analytics->>'serverUtcOffsetSeconds')::numeric not between -50400 and 50400
  or (p_analytics->>'excludedMixedPositions')::numeric not between 0 and 10000000 then return jsonb_build_object('accepted',false);end if;
 foreach v_key in array array['balance','equity','floatingBot'] loop
  if jsonb_typeof(p_analytics->v_key) is distinct from 'number' or abs((p_analytics->>v_key)::numeric)>1e12 then return jsonb_build_object('accepted',false);end if;
 end loop;
 v_as_of:=(p_analytics->>'asOf')::bigint;v_since:=(p_analytics->>'since')::bigint;
 if v_as_of<v_now-90 or v_as_of>v_now+10 or v_since<>floor(extract(epoch from v_row.created_at)) or v_since>v_as_of or jsonb_array_length(p_analytics->'daily')>92 then return jsonb_build_object('accepted',false);end if;
 v_last:=((to_timestamp(v_as_of) at time zone 'UTC')+(p_analytics->>'serverUtcOffsetSeconds')::integer*interval '1 second')::date;
 if (select count(distinct d->>'date') from jsonb_array_elements(p_analytics->'daily') d)<>jsonb_array_length(p_analytics->'daily') then return jsonb_build_object('accepted',false);end if;
 for v_day in select value from jsonb_array_elements(p_analytics->'daily') loop
  if not public.valid_galaxy_lab_statistics(v_day) or coalesce(v_day->>'date','')!~'^\d{4}-\d{2}-\d{2}$' then return jsonb_build_object('accepted',false);end if;
  v_date:=(v_day->>'date')::date;
  if v_date>v_last or v_date<v_last-91 or to_char(v_date,'YYYY-MM-DD')<>v_day->>'date'
   or (v_day->>'closedTrades')::numeric>(p_analytics->>'closedTrades')::numeric then return jsonb_build_object('accepted',false);end if;
  select jsonb_object_agg(key,value) into v_clean from jsonb_each(v_day) where key=any(v_stats||array['date']);
  v_daily:=v_daily||jsonb_build_array(v_clean);
 end loop;
 select jsonb_object_agg(key,value) into v_clean from jsonb_each(p_analytics) where key=any(v_stats||array['schemaVersion','asOf','since','currency','currencyDigits','dayBasis','serverUtcOffsetSeconds','balance','equity','floatingBot','excludedMixedPositions']);
 select * into v_archive from public.galaxy_labs_analytics_accounts where connection_id=p_id for update;
 if v_archive.metrics is not null and v_archive.metrics->>'currency' is distinct from v_clean->>'currency' then return jsonb_build_object('accepted',false);end if;
 if v_archive.metrics->'schemaVersion'='2'::jsonb and p_analytics->'schemaVersion'='1'::jsonb then return jsonb_build_object('accepted',false);end if;
 if v_archive.metrics_as_of is not null and v_archive.metrics_as_of>=v_as_of then
  return jsonb_build_object('accepted',v_archive.metrics_as_of=v_as_of and v_archive.metrics=v_clean and not exists(
   select 1 from jsonb_array_elements(v_daily) d left join public.galaxy_labs_analytics_daily saved on saved.connection_id=p_id and saved.day=(d->>'date')::date where saved.metrics is distinct from d));
 end if;
 update public.galaxy_labs_analytics_accounts set metrics=v_clean,metrics_as_of=v_as_of where connection_id=p_id;
 for v_day in select value from jsonb_array_elements(v_daily) loop
  insert into public.galaxy_labs_analytics_daily(connection_id,day,metrics,as_of) values(p_id,(v_day->>'date')::date,v_day,v_as_of)
   on conflict(connection_id,day) do update set metrics=excluded.metrics,as_of=excluded.as_of where public.galaxy_labs_analytics_daily.as_of<excluded.as_of;
 end loop;
 return jsonb_build_object('accepted',true);
exception when invalid_text_representation or numeric_value_out_of_range or datetime_field_overflow then return jsonb_build_object('accepted',false);
end;$$;

revoke all on function public.ingest_galaxy_lab_analytics(uuid,bigint,uuid,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.ingest_galaxy_lab_analytics(uuid,bigint,uuid,jsonb,jsonb) to service_role;

-- Persistent owner-only pause for every community connection, including new enrollments.
create table if not exists public.galaxy_labs_global_control(
 id boolean primary key default true check(id),paused boolean not null default false,
 revision bigint not null default 0 check(revision>=0),updated_at timestamptz not null default clock_timestamp()
);
insert into public.galaxy_labs_global_control(id) values(true) on conflict do nothing;
alter table public.galaxy_labs_global_control enable row level security;
revoke all on public.galaxy_labs_global_control from public,anon,authenticated;
grant all on public.galaxy_labs_global_control to service_role;

create or replace function public.galaxy_labs_guard_global_pause() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if coalesce((select paused from galaxy_labs_global_control where id),false) then
  if tg_table_name='galaxy_labs_connections' then
   if new.desired_state='active' then
    if tg_op='INSERT' then new.desired_state:='paused';else raise exception 'GLOBAL_PAUSED';end if;
   end if;
  elsif tg_table_name='galaxy_trade_preferences' then
   if new.auto_paused=false and exists(select 1 from galaxy_labs_connections where id::text=new.scope) then
    if tg_op='INSERT' then new.auto_paused:=true;else raise exception 'GLOBAL_PAUSED';end if;
   end if;
  end if;
 end if;
 return new;
end;$$;
drop trigger if exists galaxy_labs_global_entry_guard on public.galaxy_labs_connections;
create trigger galaxy_labs_global_entry_guard before insert or update of desired_state on public.galaxy_labs_connections
 for each row execute function public.galaxy_labs_guard_global_pause();
drop trigger if exists galaxy_labs_global_preference_guard on public.galaxy_trade_preferences;
create trigger galaxy_labs_global_preference_guard before insert or update of auto_paused on public.galaxy_trade_preferences
 for each row execute function public.galaxy_labs_guard_global_pause();

create or replace function public.galaxy_labs_seed_global_preference() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if (select paused from galaxy_labs_global_control where id) then
  insert into galaxy_trade_preferences(scope,auto_paused) values(new.id::text,true) on conflict do nothing;
 end if;
 return new;
end;$$;
drop trigger if exists galaxy_labs_global_preference_seed on public.galaxy_labs_connections;
create trigger galaxy_labs_global_preference_seed after insert on public.galaxy_labs_connections
 for each row execute function public.galaxy_labs_seed_global_preference();

do $$begin
 if to_regprocedure('public.get_galaxy_labs_before_global_pause()') is null then alter function public.get_galaxy_labs() rename to get_galaxy_labs_before_global_pause;end if;
 if to_regprocedure('public.get_galaxy_labs_admin_before_global_pause()') is null then alter function public.get_galaxy_labs_admin() rename to get_galaxy_labs_admin_before_global_pause;end if;
 if to_regprocedure('public.get_galaxy_trade_control_before_global_pause(text)') is null then alter function public.get_galaxy_trade_control(text) rename to get_galaxy_trade_control_before_global_pause;end if;
 if to_regprocedure('public.get_galaxy_trade_control_jobs_before_global_pause()') is null then alter function public.get_galaxy_trade_control_jobs() rename to get_galaxy_trade_control_jobs_before_global_pause;end if;
end;$$;

create or replace function public.get_galaxy_labs() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 return get_galaxy_labs_before_global_pause()||jsonb_build_object('globalPaused',(select paused from galaxy_labs_global_control where id));
end;$$;

create or replace function public.galaxy_labs_global_pause_state() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare control galaxy_labs_global_control; total integer;confirmed integer;excluded integer;
begin
 select * into control from galaxy_labs_global_control where id;
 select count(*) into excluded from galaxy_labs_connections where desired_state='disconnected' or expires_at<=clock_timestamp();
 select count(*),count(*) filter(where c.last_heartbeat_at>clock_timestamp()-interval '15 seconds'
  and c.heartbeat->'commandVersion'=to_jsonb(c.version) and c.heartbeat->'entryEnabled'=to_jsonb(not control.paused)
  and r.as_of>clock_timestamp()-interval '10 seconds' and r.payload->'tradeControl'->'version'='2'::jsonb
  and r.payload->'tradeControl'->'autoPaused'=to_jsonb(control.paused)
  and r.payload->'tradeControl'->'preferenceRevision'=to_jsonb(coalesce(p.revision,0)))
 into total,confirmed from galaxy_labs_connections c
 left join galaxy_trade_preferences p on p.scope=c.id::text
 left join macro_news_runtime r on r.connection_id=c.id and r.target='slot-'||c.slot::text
 where c.desired_state<>'disconnected' and (control.paused or c.expires_at is null or c.expires_at>clock_timestamp());
 return jsonb_build_object('paused',control.paused,'revision',control.revision,'updatedAt',control.updated_at,
  'total',total,'confirmed',confirmed,'pending',total-confirmed,'excluded',excluded);
end;$$;

create or replace function public.get_galaxy_labs_admin() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if not is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED';end if;
 return get_galaxy_labs_admin_before_global_pause()||jsonb_build_object('globalControl',galaxy_labs_global_pause_state());
end;$$;

create or replace function public.get_galaxy_trade_control(p_scope text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare snapshot jsonb;blocked boolean;
begin
 snapshot:=get_galaxy_trade_control_before_global_pause(p_scope);
 blocked:=exists(select 1 from galaxy_labs_connections where id::text=p_scope) and (select paused from galaxy_labs_global_control where id);
 return snapshot||jsonb_build_object('globalPaused',blocked,'autoPaused',blocked or coalesce((snapshot->>'autoPaused')::boolean,false));
end;$$;

create or replace function public.get_galaxy_trade_control_jobs() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare jobs jsonb;
begin
 jobs:=get_galaxy_trade_control_jobs_before_global_pause();
 -- The independent gate covers concurrent enrollment/resume, missing preferences and reconnection.
 return (select coalesce(jsonb_agg(j.value||jsonb_build_object('autoPaused',
  coalesce((j.value->>'autoPaused')::boolean,false) or ((select paused from galaxy_labs_global_control where id)
  and exists(select 1 from galaxy_labs_connections c where c.id::text=j.value->>'scope')))),'[]'::jsonb) from jsonb_array_elements(jobs) j);
end;$$;

create or replace function public.admin_set_galaxy_labs_global_pause(p_paused boolean,p_revision bigint) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare control galaxy_labs_global_control;
begin
 perform require_registered_member();if not is_galaxy_labs_admin() then raise exception 'ACCESS_DENIED';end if;
 if p_paused is null or p_revision is null or p_revision<0 then raise exception 'INVALID_REQUEST';end if;
 perform pg_advisory_xact_lock(20261206,5);
 select * into control from galaxy_labs_global_control where id for update;
 if p_revision<>control.revision then
  if p_paused=control.paused then return get_galaxy_labs_admin();end if;
  raise exception 'STATE_CHANGED';
 end if;
 if p_paused=control.paused then return get_galaxy_labs_admin();end if;
 update galaxy_labs_global_control set paused=p_paused,revision=revision+1,updated_at=clock_timestamp() where id;
 -- Preserve hold_break_even and volume; explicit resume lifts individual pauses only on eligible accounts.
 insert into galaxy_trade_preferences(scope,auto_paused)
 select id::text,p_paused from galaxy_labs_connections where desired_state<>'disconnected'
  and (p_paused or expires_at is null or expires_at>clock_timestamp())
 on conflict(scope) do update set auto_paused=excluded.auto_paused,revision=galaxy_trade_preferences.revision+1,updated_at=clock_timestamp();
 update galaxy_labs_connections set desired_state=case when p_paused then 'paused' else 'active' end,
  status=case when status='error' then status else 'provisioning' end,
  message_code=case when status='error' then message_code else 'PROVISIONING' end,
  version=version+1,lease_token=null,lease_until=null,updated_at=clock_timestamp()
 where desired_state<>'disconnected' and (p_paused or expires_at is null or expires_at>clock_timestamp())
  and desired_state<>case when p_paused then 'paused' else 'active' end;
 update galaxy_trade_control_runtime set hot_until=greatest(coalesce(hot_until,clock_timestamp()),clock_timestamp()+interval '60 seconds') where id;
 return get_galaxy_labs_admin();
end;$$;

revoke all on function public.galaxy_labs_guard_global_pause(),public.galaxy_labs_seed_global_preference(),public.galaxy_labs_global_pause_state(),public.get_galaxy_labs_before_global_pause(),public.get_galaxy_labs_admin_before_global_pause(),public.get_galaxy_trade_control_before_global_pause(text),public.get_galaxy_trade_control_jobs_before_global_pause(),public.get_galaxy_labs(),public.get_galaxy_labs_admin(),public.get_galaxy_trade_control(text),public.get_galaxy_trade_control_jobs(),public.admin_set_galaxy_labs_global_pause(boolean,bigint) from public,anon,authenticated;
grant execute on function public.get_galaxy_labs(),public.get_galaxy_labs_admin(),public.get_galaxy_trade_control(text),public.admin_set_galaxy_labs_global_pause(boolean,bigint) to authenticated;
grant execute on function public.get_galaxy_trade_control_jobs() to service_role;
notify pgrst,'reload schema';

-- Integrated migration: 20261210030000_galaxy_labs_multibroker_accounts.sql
-- Three isolated MT5 accounts per member; broker/server identity remains native and exact.
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_user_id_key;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_login_key;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_server_check;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_symbol_check;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_connections_slot_check;
-- Older deployments used an additional account/server coupling check.
do $$declare row record;begin
 for row in select conname from pg_constraint where conrelid='public.galaxy_labs_connections'::regclass and contype='c' and pg_get_constraintdef(oid) like '%server%' loop
  execute format('alter table public.galaxy_labs_connections drop constraint %I',row.conname);
 end loop;
end;$$;
alter table public.galaxy_labs_connections add column if not exists account_index smallint not null default 1;
alter table public.galaxy_labs_connections add column if not exists broker text not null default 'deriv';
alter table public.galaxy_labs_connections add column if not exists account_purpose text not null default 'demo';
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_member_account_index;
alter table public.galaxy_labs_connections add constraint galaxy_labs_member_account_index unique(user_id,account_index);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_native_account_identity;
alter table public.galaxy_labs_connections add constraint galaxy_labs_native_account_identity unique(server,login);
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_account_index_bounds;
alter table public.galaxy_labs_connections add constraint galaxy_labs_account_index_bounds check(account_index between 1 and 3);
alter table public.galaxy_labs_connections add constraint galaxy_labs_connections_slot_check check(slot between 1 and 12);
alter table public.galaxy_labs_runtime drop constraint if exists galaxy_labs_runtime_capacity_check;
alter table public.galaxy_labs_runtime add constraint galaxy_labs_runtime_capacity_check check(capacity between 2 and 12);

create or replace function public.galaxy_lab_broker_valid(p_broker text,p_server text,p_type text,p_symbol text,p_purpose text) returns boolean
language sql immutable set search_path=public as $$select coalesce(
 p_broker in ('deriv','eightcap','ftmo','fundingpips','vantage','other') and p_type in ('demo','real')
 and p_purpose in ('demo','live','funded') and p_server ~ '^[A-Za-z][A-Za-z0-9 ._-]{2,79}$'
 and p_symbol ~* '^(XAUUSD|GOLD)[A-Za-z0-9._-]{0,12}$'
 and (p_broker<>'deriv' or p_server=case when p_type='real' then 'DerivSVG-Server' else 'Deriv-Demo' end),false)$$;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_labs_broker_identity;
alter table public.galaxy_labs_connections add constraint galaxy_labs_broker_identity check(galaxy_lab_broker_valid(broker,server,account_type,symbol,account_purpose));

drop function if exists public.reserve_galaxy_lab(uuid,text,text,text);
create or replace function public.reserve_galaxy_lab(p_user uuid,p_login text,p_encrypted_password text,p_account_type text default 'demo',p_broker text default 'deriv',p_server text default null,p_symbol text default 'XAUUSD',p_account_purpose text default null) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_slot smallint;v_index smallint;v_capacity integer;v_server text:=coalesce(p_server,case when p_account_type='real' then 'DerivSVG-Server' else 'Deriv-Demo' end);
 v_purpose text:=coalesce(p_account_purpose,case when p_account_type='real' then 'live' else 'demo' end);v_row galaxy_labs_connections;v_attempt galaxy_labs_attempts;
begin
 if not galaxy_lab_broker_valid(p_broker,v_server,p_account_type,p_symbol,v_purpose) then raise exception 'INVALID_SERVER';end if;
 if not exists(select 1 from profiles where id=p_user and status='ACTIVE' and not is_guest) then raise exception 'ACCESS_DENIED';end if;
 if not exists(select 1 from galaxy_labs_protected_accounts) then raise exception 'SERVICE_UNAVAILABLE';end if;
 if p_login is null or p_login !~ '^[1-9][0-9]{0,17}$' or exists(select 1 from galaxy_labs_protected_accounts where login=p_login) then raise exception 'INVALID_LOGIN';end if;
 if p_encrypted_password is null or length(p_encrypted_password) not between 64 and 2048 or p_encrypted_password !~ '^[A-Za-z0-9+/]+={0,2}$' then raise exception 'INVALID_PASSWORD';end if;
 perform pg_advisory_xact_lock(20261203,2);
 if (select count(*) from galaxy_labs_connections where user_id=p_user)>=3 then raise exception 'ACCOUNT_LIMIT_REACHED';end if;
 if exists(select 1 from galaxy_labs_connections where server=v_server and login=p_login) then raise exception 'ACCOUNT_ALREADY_CONNECTED';end if;
 if not exists(select 1 from galaxy_labs_runtime where id and worker_seen_at>=clock_timestamp()-interval '45 seconds') then raise exception 'WORKER_OFFLINE';end if;
 select capacity into v_capacity from galaxy_labs_runtime where id;
 select candidate::smallint into v_slot from generate_series(1,v_capacity) candidate where not exists(select 1 from galaxy_labs_connections where slot=candidate) order by candidate limit 1;
 if v_slot is null then raise exception 'CAPACITY_FULL';end if;
 select candidate::smallint into v_index from generate_series(1,3) candidate where not exists(select 1 from galaxy_labs_connections where user_id=p_user and account_index=candidate) order by candidate limit 1;
 insert into galaxy_labs_attempts(user_id) values(p_user) on conflict do nothing;
 select * into v_attempt from galaxy_labs_attempts where user_id=p_user for update;
 if v_attempt.window_started_at<clock_timestamp()-interval '10 minutes' then update galaxy_labs_attempts set attempts=0,window_started_at=clock_timestamp() where user_id=p_user;
 elsif v_attempt.attempts>=6 then raise exception 'RATE_LIMITED';end if;
 update galaxy_labs_attempts set attempts=attempts+1 where user_id=p_user;
 insert into galaxy_labs_connections(user_id,slot,account_index,login,encrypted_password,account_type,server,symbol,broker,account_purpose)
 values(p_user,v_slot,v_index,p_login,p_encrypted_password,p_account_type,v_server,p_symbol,p_broker,v_purpose) returning * into v_row;
 return jsonb_build_object('id',v_row.id,'slot',v_row.slot,'accountIndex',v_row.account_index);
end;$$;

do $$begin
 if to_regprocedure('public.galaxy_lab_view_before_multibroker(public.galaxy_labs_connections)') is null then alter function public.galaxy_lab_view(public.galaxy_labs_connections) rename to galaxy_lab_view_before_multibroker;end if;
 if to_regprocedure('public.claim_galaxy_lab_jobs_before_multibroker()') is null then alter function public.claim_galaxy_lab_jobs() rename to claim_galaxy_lab_jobs_before_multibroker;end if;
end;$$;
create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language sql stable security definer set search_path=public as $$select galaxy_lab_view_before_multibroker(p_row)||jsonb_build_object('accountIndex',p_row.account_index,'broker',p_row.broker,'accountPurpose',p_row.account_purpose)$$;

-- The public wrapper keeps the persistent global pause field and authorization.
create or replace function public.get_galaxy_labs_before_global_pause() returns jsonb
language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=require_registered_member();v_count integer;v_capacity integer;v_rows jsonb;v_result jsonb;
begin
 perform expire_galaxy_labs();
 select capacity,(select count(*) from galaxy_labs_connections) into v_capacity,v_count from galaxy_labs_runtime where id;
 select coalesce(jsonb_agg(galaxy_lab_view(c) order by account_index),'[]'::jsonb) into v_rows from galaxy_labs_connections c where user_id=v_user;
 v_result:=jsonb_build_object('capacity',v_capacity,'occupied',v_count,'available',greatest(0,v_capacity-v_count),'accountLimit',3,
  'remainingAccounts',greatest(0,3-jsonb_array_length(v_rows)),'connections',v_rows,'connection',v_rows->0,
  'workerOnline',coalesce((select worker_seen_at>=clock_timestamp()-interval '45 seconds' from galaxy_labs_runtime where id),false),
  'canAdmin',is_galaxy_labs_admin(),'serverNow',clock_timestamp());
 return v_result||jsonb_build_object('slots',(select coalesce(jsonb_agg(jsonb_build_object('slot',n,'status',case when c.id is null then 'available' else galaxy_lab_view(c)->>'status' end) order by n),'[]'::jsonb) from generate_series(1,v_capacity) n left join galaxy_labs_connections c on c.slot=n));
end;$$;
create or replace function public.claim_galaxy_lab_jobs() returns jsonb
language plpgsql security definer set search_path=public as $$
declare result jsonb;rows jsonb;
begin
 result:=claim_galaxy_lab_jobs_before_multibroker();
 select coalesce(jsonb_agg(j.value||jsonb_build_object('broker',c.broker,'symbol',c.symbol,'accountIndex',c.account_index,'accountPurpose',c.account_purpose) order by c.slot),'[]'::jsonb)
 into rows from jsonb_array_elements(result->'jobs') j join galaxy_labs_connections c on c.id::text=j.value->>'id';
 return result||jsonb_build_object('jobs',rows);
end;$$;

-- Preserve all existing proof/risk checks; only replace the fixed instrument assertion.
do $$declare name text;definition text;begin
 foreach name in array array['public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean)','public.ingest_galaxy_lab_analytics(uuid,bigint,uuid,jsonb,jsonb)'] loop
  select pg_get_functiondef(name::regprocedure) into definition;
  definition:=replace(definition,concat('p_heartbeat->>',chr(39),'symbol',chr(39),'=',chr(39),'XAUUSD',chr(39)),concat('p_heartbeat->>',chr(39),'symbol',chr(39),'=v_row.symbol'));
  execute definition;
 end loop;
 select pg_get_functiondef('public.set_galaxy_labs_capacity(integer)'::regprocedure) into definition;
 execute replace(definition,'between 2 and 7','between 2 and 12');
end;$$;
revoke all on function public.galaxy_lab_broker_valid(text,text,text,text,text),public.galaxy_lab_view_before_multibroker(public.galaxy_labs_connections),public.claim_galaxy_lab_jobs_before_multibroker(),public.galaxy_lab_view(public.galaxy_labs_connections),public.get_galaxy_labs_before_global_pause(),public.reserve_galaxy_lab(uuid,text,text,text,text,text,text,text),public.claim_galaxy_lab_jobs() from public,anon,authenticated;
grant execute on function public.reserve_galaxy_lab(uuid,text,text,text,text,text,text,text),public.claim_galaxy_lab_jobs() to service_role;
notify pgrst,'reload schema';

update public.galaxy_labs_connections set account_purpose='live' where account_type='real' and account_purpose='demo';

-- Integrated migration: 20261210040000_galaxy_trade_fleet.sql
-- One authorized batch, independent native receipts. No broker-side atomicity is implied.
alter table public.galaxy_trade_close_requests add column if not exists batch_id uuid;
alter table public.galaxy_trade_close_requests add column if not exists sl_distance numeric;
alter table public.galaxy_trade_close_requests add column if not exists tp_distance numeric;
alter table public.galaxy_trade_close_requests add column if not exists trailing_distance numeric;
alter table public.galaxy_trade_close_requests drop constraint if exists galaxy_trade_close_requests_action_check;
alter table public.galaxy_trade_close_requests add constraint galaxy_trade_close_requests_action_check check(action in ('BUY','SELL','CLOSE_PROFIT','CLOSE','MODIFY','BE_ONE'));
alter table public.galaxy_trade_close_requests drop constraint if exists galaxy_trade_close_requests_result_check;
alter table public.galaxy_trade_close_requests add constraint galaxy_trade_close_requests_result_check check(result in ('CLOSED','OPENED','MODIFIED','BE_ARMED','BE_APPLIED','UNCONFIRMED','EXPIRED','POSITION_CHANGED','QUOTE_UNAVAILABLE','NOT_IN_PROFIT','TRADING_UNAVAILABLE','EXPOSURE_EXISTS','RISK_REJECTED','NEWS_BLOCKED','LOT_CHANGED','ORDER_REJECTED','INVALID_STOPS'));
alter table public.galaxy_trade_close_requests drop constraint if exists galaxy_trade_command_shape;
alter table public.galaxy_trade_close_requests add constraint galaxy_trade_command_shape check(
 (action in ('CLOSE_PROFIT','CLOSE','MODIFY','BE_ONE') and ticket is not null and position_id is not null and lot_cap is null) or
 (action in ('BUY','SELL') and ticket is null and position_id is null and lot_cap>0 and lot_cap<=1000000));
create table if not exists public.galaxy_trade_batches(
 id uuid primary key,requested_by uuid not null references public.profiles(id),payload jsonb not null,created_at timestamptz not null default clock_timestamp(),
 expires_at timestamptz not null default clock_timestamp()+interval '30 seconds'
);
alter table public.galaxy_trade_batches enable row level security;
revoke all on public.galaxy_trade_batches from public,anon,authenticated;
grant all on public.galaxy_trade_batches to service_role;
create table if not exists public.galaxy_trade_batch_skips(batch_id uuid not null references public.galaxy_trade_batches(id) on delete cascade,connection_id uuid not null,status text not null,primary key(batch_id,connection_id));
alter table public.galaxy_trade_batch_skips enable row level security;
revoke all on public.galaxy_trade_batch_skips from public,anon,authenticated;
grant all on public.galaxy_trade_batch_skips to service_role;
create index if not exists galaxy_trade_batch_commands on public.galaxy_trade_close_requests(batch_id);

create or replace function public.get_galaxy_trade_batch(p_id uuid) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare actor uuid:=require_registered_member();batch galaxy_trade_batches;rows jsonb;
begin
 select * into batch from galaxy_trade_batches where id=p_id;
 if not found or (batch.requested_by<>actor and not is_galaxy_labs_admin()) then raise exception 'ACCESS_DENIED';end if;
 select coalesce(jsonb_agg(jsonb_build_object('connectionId',q.scope,'requestId',q.id,'action',q.action,'ticket',q.ticket,'positionId',q.position_id,
  'status',coalesce(q.result,case when q.expires_at<clock_timestamp() then 'EXPIRED' else 'PENDING' end),'volume',q.executed_volume,'brokerTicket',q.broker_ticket) order by q.created_at,q.id),'[]'::jsonb)
 into rows from galaxy_trade_close_requests q where q.batch_id=p_id;
 rows:=rows||coalesce((select jsonb_agg(jsonb_build_object('connectionId',connection_id,'requestId','skip-'||connection_id::text,'action',batch.payload->>'action','status',status)) from galaxy_trade_batch_skips where batch_id=p_id),'[]'::jsonb);
 return jsonb_build_object('id',batch.id,'action',batch.payload->>'action','createdAt',batch.created_at,'expiresAt',batch.expires_at,'results',rows,
  'pending',(select count(*) from galaxy_trade_close_requests where batch_id=p_id and result is null and expires_at>clock_timestamp()));
end;$$;

create or replace function public.request_galaxy_trade_batch(p_id uuid,p_action text,p_targets jsonb,p_settings jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare actor uuid:=require_registered_member();administrator boolean:=is_galaxy_labs_admin();saved galaxy_trade_batches;target jsonb;position jsonb;
 connection galaxy_labs_connections;snapshot jsonb;payload jsonb;positions jsonb;cap numeric;sl numeric;tp numeric;trail_value numeric;side text:=coalesce(p_settings->>'sideFilter','ALL');count_targets integer;skips jsonb:='[]'::jsonb;reason text;
begin
 if p_id is null or p_action not in ('BUY','SELL','MODIFY','CLOSE','BE_ONE','CONFIGURE_LOTS') or p_action is null
  or jsonb_typeof(p_targets) is distinct from 'array' or jsonb_array_length(p_targets) not between 1 and 12 or jsonb_typeof(p_settings) is distinct from 'object'
  or side not in ('ALL','BUY','SELL') then raise exception 'INVALID_REQUEST';end if;
 count_targets:=jsonb_array_length(p_targets);
 if not administrator and count_targets>3 then raise exception 'ACCESS_DENIED';end if;
 if (select count(distinct x->>'connectionId') from jsonb_array_elements(p_targets) x)<>count_targets then raise exception 'INVALID_REQUEST';end if;
 foreach side in array array['slDistance','tpDistance','trailingDistance'] loop
  if p_settings ? side and p_settings->side<>'null'::jsonb and (jsonb_typeof(p_settings->side)<>'number' or (p_settings->>side)::numeric<0 or (p_settings->>side)::numeric>10000
   or (side='slDistance' and (p_settings->>side)::numeric=0)) then raise exception 'INVALID_REQUEST';end if;
 end loop;
 side:=coalesce(p_settings->>'sideFilter','ALL');sl:=(p_settings->>'slDistance')::numeric;tp:=(p_settings->>'tpDistance')::numeric;trail_value:=(p_settings->>'trailingDistance')::numeric;
 payload:=jsonb_build_object('action',p_action,'targets',p_targets,'settings',p_settings);
 perform pg_advisory_xact_lock(20261206,5);
 select * into saved from galaxy_trade_batches where id=p_id;
 if found then
  if saved.requested_by<>actor or saved.payload<>payload then raise exception 'INVALID_REQUEST';end if;
  return get_galaxy_trade_batch(p_id);
 end if;
 -- Validate every selected identity before publishing any command.
 for target in select value from jsonb_array_elements(p_targets) loop
  select * into connection from galaxy_labs_connections where id::text=target->>'connectionId' for update;
  if not found or (not administrator and connection.user_id<>actor) then raise exception 'ACCESS_DENIED';end if;
  snapshot:=get_galaxy_trade_control(connection.id::text);
  reason:=null;
  if snapshot->'fresh' is distinct from 'true'::jsonb or snapshot->'workerOnline' is distinct from 'true'::jsonb
   or snapshot->'control'->'ready' is distinct from 'true'::jsonb or (snapshot->>'asOf')::timestamptz<clock_timestamp()-interval '5 seconds' then reason:='WORKER_OFFLINE';
  elsif snapshot->'control'->'version' is distinct from '3'::jsonb then reason:='UNSUPPORTED';
  elsif target->>'identityKey' is distinct from snapshot->>'identityKey' then reason:='POSITION_CHANGED';end if;
  if reason is not null then
   if p_action in ('BUY','SELL','CONFIGURE_LOTS') then raise exception using message=reason;
   else skips:=skips||jsonb_build_array(jsonb_build_object('connectionId',connection.id,'status',reason));continue;end if;
  end if;
  if p_action in ('BUY','SELL','CONFIGURE_LOTS') then
   if connection.desired_state='disconnected' then raise exception 'TRADING_UNAVAILABLE';end if;
   if connection.expires_at<=clock_timestamp() then raise exception 'ACCOUNT_EXPIRED';end if;
   cap:=(target->>'lotSize')::numeric;
   if jsonb_typeof(target->'lotSize') is distinct from 'number' or cap is null or cap<=0 or cap>1000000 then raise exception 'RISK_REJECTED';end if;
   if connection.heartbeat->'lotControlVersion' is distinct from '1'::jsonb or jsonb_typeof(connection.heartbeat->'volumeMin') is distinct from 'number'
    or jsonb_typeof(connection.heartbeat->'volumeMax') is distinct from 'number' or coalesce((connection.heartbeat->>'volumeStep')::numeric,0)<=0
    or cap<(connection.heartbeat->>'volumeMin')::numeric or cap>(connection.heartbeat->>'volumeMax')::numeric
    or abs(cap/(connection.heartbeat->>'volumeStep')::numeric-round(cap/(connection.heartbeat->>'volumeStep')::numeric))>0.000001 then raise exception 'INVALID_LOT_SIZE';end if;
  end if;
  if p_action in ('BUY','SELL') and (snapshot->'control'->'accountEnabled' is distinct from 'true'::jsonb or snapshot->'control'->'exposure' is distinct from 'false'::jsonb
   or snapshot->'control'->'uncertain' is distinct from 'false'::jsonb or snapshot->'control'->(case when p_action='BUY' then 'canBuy' else 'canSell' end) is distinct from 'true'::jsonb) then raise exception 'EXPOSURE_EXISTS';end if;
  if exists(select 1 from galaxy_trade_close_requests where scope=connection.id::text and result is null and expires_at>clock_timestamp()) then
   if p_action in ('BUY','SELL','CONFIGURE_LOTS') then raise exception 'CLOSE_PENDING';
   else skips:=skips||jsonb_build_array(jsonb_build_object('connectionId',connection.id,'status','CLOSE_PENDING'));continue;end if;
  end if;
  if p_action not in ('BUY','SELL','CONFIGURE_LOTS') and not exists(select 1 from jsonb_array_elements(coalesce(snapshot->'control'->'positions','[]'::jsonb)) p where side='ALL' or p->>'side'=side) then
   skips:=skips||jsonb_build_array(jsonb_build_object('connectionId',connection.id,'status','NO_POSITION'));continue;
  end if;
 end loop;
 insert into galaxy_trade_batches(id,requested_by,payload) values(p_id,actor,payload);
 insert into galaxy_trade_batch_skips(batch_id,connection_id,status) select p_id,(value->>'connectionId')::uuid,value->>'status' from jsonb_array_elements(skips);
 for target in select value from jsonb_array_elements(p_targets) loop
  if exists(select 1 from galaxy_trade_batch_skips where batch_id=p_id and connection_id::text=target->>'connectionId') then continue;end if;
  select * into connection from galaxy_labs_connections where id::text=target->>'connectionId';snapshot:=get_galaxy_trade_control(connection.id::text);
  if p_action='CONFIGURE_LOTS' then
   update galaxy_labs_connections set lot_size=(target->>'lotSize')::numeric,version=version+1,lease_token=null,lease_until=null,status='provisioning',message_code='PROVISIONING',updated_at=clock_timestamp()
   where id=connection.id and lot_size is distinct from (target->>'lotSize')::numeric;
  elsif p_action in ('BUY','SELL') then
   insert into galaxy_trade_close_requests(id,scope,requested_by,identity_key,action,lot_cap,batch_id,sl_distance,tp_distance,trailing_distance,expires_at)
   values(gen_random_uuid(),connection.id::text,actor,target->>'identityKey',p_action,(target->>'lotSize')::numeric,p_id,sl,tp,trail_value,least(clock_timestamp()+interval '10 seconds',coalesce(connection.expires_at,'infinity'::timestamptz)));
  else
   for position in select value from jsonb_array_elements(snapshot->'control'->'positions') p where side='ALL' or p.value->>'side'=side loop
    insert into galaxy_trade_close_requests(id,scope,requested_by,identity_key,action,ticket,position_id,batch_id,sl_distance,tp_distance,trailing_distance,expires_at)
    values(gen_random_uuid(),connection.id::text,actor,target->>'identityKey',p_action,position->>'ticket',position->>'positionId',p_id,sl,tp,trail_value,clock_timestamp()+interval '30 seconds');
   end loop;
  end if;
 end loop;
 update galaxy_trade_control_runtime set hot_until=greatest(coalesce(hot_until,clock_timestamp()),clock_timestamp()+interval '60 seconds') where id;
 return get_galaxy_trade_batch(p_id)||jsonb_build_object('configured',p_action='CONFIGURE_LOTS');
exception when invalid_text_representation or numeric_value_out_of_range then raise exception 'INVALID_REQUEST';
end;$$;

-- Keep legacy snapshots/controls, adding member operation rights only for their own accounts.
do $$begin if to_regprocedure('public.get_galaxy_trade_control_before_fleet(text)') is null then alter function public.get_galaxy_trade_control(text) rename to get_galaxy_trade_control_before_fleet;end if;end;$$;
create or replace function public.get_galaxy_trade_control(p_scope text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare snapshot jsonb;permitted boolean;
begin
 snapshot:=get_galaxy_trade_control_before_fleet(p_scope);
 permitted:=is_galaxy_labs_admin() or exists(select 1 from galaxy_labs_connections where id::text=p_scope and user_id=auth.uid());
 return snapshot||jsonb_build_object('canOperate',permitted,'canClose',permitted);
end;$$;

create or replace function public.get_galaxy_trade_control_jobs() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare jobs jsonb;
begin
 update galaxy_trade_close_requests q set result=r.payload->'tradeControl'->>'lastResult',acknowledged_at=clock_timestamp(),
  executed_volume=case when r.payload->'tradeControl'->>'lastResult'='OPENED' then (r.payload->'tradeControl'->>'lastVolume')::numeric else null end,
  broker_ticket=nullif(r.payload->'tradeControl'->>'lastTicket','0')
 from macro_news_runtime r where (q.result is null or q.result in ('UNCONFIRMED','BE_ARMED')) and q.scope=coalesce(r.connection_id::text,r.target)
  and q.id::text=r.payload->'tradeControl'->>'lastRequest' and q.identity_key=r.payload->>'identityKey' and r.as_of>clock_timestamp()-interval '10 seconds'
  and r.payload->'tradeControl'->>'lastResult' in ('CLOSED','OPENED','MODIFIED','BE_ARMED','BE_APPLIED','UNCONFIRMED','EXPIRED','POSITION_CHANGED','QUOTE_UNAVAILABLE','NOT_IN_PROFIT','TRADING_UNAVAILABLE','EXPOSURE_EXISTS','RISK_REJECTED','NEWS_BLOCKED','LOT_CHANGED','ORDER_REJECTED','INVALID_STOPS');
 select coalesce(jsonb_agg(jsonb_build_object('scope',s.scope,'target',r.target,'connectionId',r.connection_id,'identityKey',r.payload->'identityKey',
  'holdBreakEven',coalesce(p.hold_break_even,false),'revision',coalesce(p.revision,0),'autoPaused',coalesce(p.auto_paused,false) or (c.id is not null and (select paused from galaxy_labs_global_control where id)),
  'command',case when command.id is null then null else jsonb_build_object('id',command.id,'action',command.action,'ticket',command.ticket,'positionId',command.position_id,
   'identityKey',command.identity_key,'lotCap',command.lot_cap,'slDistance',command.sl_distance,'tpDistance',command.tp_distance,'trailingDistance',command.trailing_distance,'expiresAt',floor(extract(epoch from command.expires_at))::bigint) end)),'[]'::jsonb)
 into jobs from macro_news_runtime r left join galaxy_labs_connections c on c.id=r.connection_id and r.target='slot-'||c.slot::text
 cross join lateral(select case when r.target in ('owner-demo','owner-real') then r.target else c.id::text end scope) s
 left join galaxy_trade_preferences p on p.scope=s.scope
 left join lateral(select * from galaxy_trade_close_requests q where q.scope=s.scope and q.result is null and q.expires_at>clock_timestamp() and q.identity_key=r.payload->>'identityKey' order by q.created_at,q.id limit 1) command on true
 where s.scope is not null and r.as_of>clock_timestamp()-interval '10 seconds' and r.payload->'tradeControl'->'version' in ('1'::jsonb,'2'::jsonb,'3'::jsonb);
 return jobs;
end;$$;

do $$declare name text;definition text;begin
 foreach name in array array['public.ingest_macro_news(jsonb,jsonb,timestamptz)','public.ingest_galaxy_trade_reports(jsonb,timestamptz)','public.get_galaxy_trade_controls(text[])','public.galaxy_labs_global_pause_state()','public.set_galaxy_automation_pause(text,boolean)','public.request_galaxy_manual_entry(text,text,text,uuid)','public.request_galaxy_profit_close(text,text,text,text)'] loop
  select pg_get_functiondef(name::regprocedure) into definition;
  definition:=replace(definition,'jsonb_array_length(p_reports)>9','jsonb_array_length(p_reports)>14');
  definition:=replace(definition,'not between 1 and 9','not between 1 and 14');
  definition:=replace(definition,concat('r.payload->',chr(39),'tradeControl',chr(39),'->',chr(39),'version',chr(39),'=',chr(39),'2',chr(39),'::jsonb'),concat('r.payload->',chr(39),'tradeControl',chr(39),'->',chr(39),'version',chr(39),' in (',chr(39),'2',chr(39),'::jsonb,',chr(39),'3',chr(39),'::jsonb)'));
  definition:=replace(definition,concat('snapshot->',chr(39),'control',chr(39),'->',chr(39),'version',chr(39),' is distinct from ',chr(39),'2',chr(39),'::jsonb'),concat('coalesce(snapshot->',chr(39),'control',chr(39),'->',chr(39),'version',chr(39),' not in (',chr(39),'2',chr(39),'::jsonb,',chr(39),'3',chr(39),'::jsonb),true)'));
  definition:=replace(definition,'not in (''1''::jsonb,''2''::jsonb)','not in (''1''::jsonb,''2''::jsonb,''3''::jsonb)');
  execute definition;
 end loop;
end;$$;
revoke all on function public.get_galaxy_trade_batch(uuid),public.request_galaxy_trade_batch(uuid,text,jsonb,jsonb),public.get_galaxy_trade_control_before_fleet(text),public.get_galaxy_trade_control(text),public.get_galaxy_trade_control_jobs() from public,anon,authenticated;
grant execute on function public.get_galaxy_trade_batch(uuid),public.request_galaxy_trade_batch(uuid,text,jsonb,jsonb),public.get_galaxy_trade_control(text) to authenticated;
grant execute on function public.get_galaxy_trade_control_jobs() to service_role;
notify pgrst,'reload schema';

-- Integrated migration: 20261211010000_galaxy_strategy_modes.sql
-- Account-selectable strategies and private versioned learning storage.
alter table public.galaxy_labs_connections add column if not exists strategy_id text not null default 'ranges';
alter table public.galaxy_labs_connections add column if not exists strategy_revision bigint not null default 0;
alter table public.galaxy_labs_connections drop constraint if exists galaxy_strategy_selection;
alter table public.galaxy_labs_connections add constraint galaxy_strategy_selection check(strategy_id in ('ranges','liquidity_sweep','adaptive_runner') and strategy_revision between 0 and 9007199254740991);

create table if not exists public.galaxy_strategy_requests(
 request_id uuid primary key,user_id uuid not null,strategy_id text not null,targets jsonb not null,response jsonb not null,
 created_at timestamptz not null default clock_timestamp()
);
-- Keep individual outcomes, including actual execution costs; deduplicate windows in the training view.
create table if not exists public.galaxy_strategy_samples(
 connection_id uuid not null,sample_id text not null,strategy_id text not null,group_id text not null,
 at bigint not null,sample jsonb not null,created_at timestamptz not null default clock_timestamp(),
 primary key(connection_id,sample_id)
);
create index if not exists galaxy_strategy_samples_window on public.galaxy_strategy_samples(strategy_id,group_id,at);
create table if not exists public.galaxy_strategy_models(
 strategy_id text not null,version bigint not null,validation_through bigint not null,sha256 text not null,artifact jsonb not null,
 created_at timestamptz not null default clock_timestamp(),primary key(strategy_id,version),unique(strategy_id,sha256)
);
alter table public.galaxy_strategy_requests enable row level security;
alter table public.galaxy_strategy_samples enable row level security;
alter table public.galaxy_strategy_models enable row level security;
revoke all on public.galaxy_strategy_requests,public.galaxy_strategy_samples,public.galaxy_strategy_models from public,anon,authenticated;
grant all on public.galaxy_strategy_requests,public.galaxy_strategy_samples,public.galaxy_strategy_models to service_role;

create or replace function public.galaxy_strategy_number(p jsonb,lo numeric default -1000000,hi numeric default 1000000) returns boolean
language plpgsql immutable set search_path=public,pg_temp as $$begin
 return coalesce(jsonb_typeof(p)='number' and (p#>>'{}')::numeric between lo and hi,false);
exception when others then return false;end;$$;
create or replace function public.galaxy_strategy_integer(p jsonb,lo numeric default 0,hi numeric default 9007199254740991) returns boolean
language plpgsql immutable set search_path=public,pg_temp as $$begin
 return galaxy_strategy_number(p,lo,hi) and (p#>>'{}')::numeric=trunc((p#>>'{}')::numeric);
exception when others then return false;end;$$;
create or replace function public.galaxy_strategy_text(p jsonb,n integer) returns boolean
language sql immutable set search_path=public,pg_temp as $$select coalesce(jsonb_typeof(p)='string' and length(p#>>'{}') between 1 and n and (p#>>'{}')!~'[[:cntrl:]]',false)$$;
create or replace function public.galaxy_strategy_vector(p jsonb,lo numeric default -1000000,hi numeric default 1000000) returns boolean
language plpgsql immutable set search_path=public,pg_temp as $$declare v jsonb;begin
 if jsonb_typeof(p) is distinct from 'array' or jsonb_array_length(p)<>8 then return false;end if;
 for v in select value from jsonb_array_elements(p) loop if not galaxy_strategy_number(v,lo,hi) then return false;end if;end loop;return true;
end;$$;
create or replace function public.galaxy_strategy_sample_valid(p jsonb) returns boolean
language plpgsql immutable set search_path=public,pg_temp as $$begin
 return coalesce(jsonb_typeof(p)='object' and galaxy_strategy_text(p->'id',160) and galaxy_strategy_text(p->'groupId',200)
  and galaxy_strategy_integer(p->'at') and p->>'strategyId' in ('liquidity_sweep','adaptive_runner') and p->'policyVersion'='1'::jsonb
  and galaxy_strategy_vector(p->'features') and p->'label' in ('0'::jsonb,'1'::jsonb,'null'::jsonb)
  and (p->'resolvedAt'='null'::jsonb or galaxy_strategy_integer(p->'resolvedAt',(p->>'at')::numeric))
  and (p->'label'='null'::jsonb or p->'resolvedAt'<>'null'::jsonb)
  and (p->'netReturnR'='null'::jsonb or galaxy_strategy_number(p->'netReturnR'))
  and (p->'reason'='""'::jsonb or galaxy_strategy_text(p->'reason',256)),false);
exception when others then return false;end;$$;
create or replace function public.galaxy_strategy_model_valid(p jsonb) returns boolean
language plpgsql immutable set search_path=public,pg_temp as $$declare m jsonb:=p->'metrics';k text;begin
 if jsonb_typeof(p) is distinct from 'object' or octet_length(p::text)>131072 then return false;end if;
 if not coalesce(galaxy_strategy_integer(p->'version',1) and p->'policyVersion'='1'::jsonb and p->'featureVersion'='1'::jsonb
  and galaxy_strategy_vector(p->'weights',-20,20) and galaxy_strategy_vector(p->'mean') and galaxy_strategy_vector(p->'scale',0.000001)
  and galaxy_strategy_number(p->'bias',-20,20) and galaxy_strategy_integer(p->'trainSamples',200,10000000)
  and galaxy_strategy_integer(p->'validationSamples',100,10000000) and galaxy_strategy_integer(p->'trainingThrough')
  and galaxy_strategy_integer(p->'validationThrough',(p->>'trainingThrough')::numeric+1)
  and galaxy_strategy_integer(p->'trainedAt',(p->>'validationThrough')::numeric)
  and jsonb_typeof(p->'sha256')='string' and p->>'sha256' ~ '^[a-f0-9]{64}$' and jsonb_typeof(m)='object',false) then return false;end if;
 if (p-array['version','policyVersion','featureVersion','weights','mean','scale','bias','trainSamples','validationSamples','trainingThrough','validationThrough','trainedAt','metrics','sha256'])<>'{}'::jsonb
  or (m-array['logLoss','baselineLogLoss','activeLogLoss','meanNetR','baselineMeanNetR','maxDrawdownR','baselineMaxDrawdownR','validationCostSamples','selectedCostSamples'])<>'{}'::jsonb then return false;end if;
 foreach k in array array['logLoss','baselineLogLoss','maxDrawdownR','baselineMaxDrawdownR'] loop
  if not galaxy_strategy_number(m->k,0,1000000) then return false;end if;
 end loop;
 return coalesce((m->'activeLogLoss'='null'::jsonb or galaxy_strategy_number(m->'activeLogLoss',0,1000000))
  and galaxy_strategy_number(m->'meanNetR') and galaxy_strategy_number(m->'baselineMeanNetR')
  and galaxy_strategy_integer(m->'validationCostSamples',100,(p->>'validationSamples')::numeric)
  and galaxy_strategy_integer(m->'selectedCostSamples',30,(p->>'validationSamples')::numeric)
  and (m->>'logLoss')::numeric<(m->>'baselineLogLoss')::numeric
  and (m->'activeLogLoss'='null'::jsonb or (m->>'logLoss')::numeric<(m->>'activeLogLoss')::numeric)
  and (m->>'meanNetR')::numeric>=(m->>'baselineMeanNetR')::numeric
  and (m->>'maxDrawdownR')::numeric<=(m->>'baselineMaxDrawdownR')::numeric,false);
exception when others then return false;end;$$;

create or replace function public.set_galaxy_lab_strategies(p_request_id uuid,p_strategy text,p_targets jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare uid uuid:=require_registered_member();admin boolean:=is_galaxy_labs_admin();t jsonb;c galaxy_labs_connections;canonical jsonb;previous galaxy_strategy_requests;result jsonb;rows jsonb:='[]'::jsonb;n integer;
begin
 if p_request_id is null or p_strategy is null or p_strategy not in ('ranges','liquidity_sweep','adaptive_runner') or jsonb_typeof(p_targets) is distinct from 'array' then raise exception 'INVALID_REQUEST';end if;
 n:=jsonb_array_length(p_targets);if n<1 or n>12 or (not admin and n>3) then raise exception 'INVALID_REQUEST';end if;
 for t in select value from jsonb_array_elements(p_targets) loop
  if jsonb_typeof(t) is distinct from 'object' or jsonb_typeof(t->'connectionId') is distinct from 'string'
   or t->>'connectionId' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
   or not galaxy_strategy_integer(t->'revision') then raise exception 'INVALID_REQUEST';end if;
 end loop;
 if (select count(distinct (value->>'connectionId')::uuid) from jsonb_array_elements(p_targets))<>n then raise exception 'INVALID_REQUEST';end if;
 select jsonb_agg(jsonb_build_object('connectionId',(value->>'connectionId')::uuid,'revision',(value->>'revision')::bigint) order by (value->>'connectionId')::uuid) into canonical from jsonb_array_elements(p_targets);
 -- One lock orders group requests and idempotence checks. All ownership is checked before CAS or any write.
 perform pg_advisory_xact_lock(20261211,1);
 for t in select value from jsonb_array_elements(canonical) loop
  select * into c from galaxy_labs_connections where id=(t->>'connectionId')::uuid for update;
  if not found then raise exception 'CONNECTION_NOT_FOUND';end if;
  if not admin and c.user_id<>uid then raise exception 'ACCESS_DENIED';end if;
 end loop;
 select * into previous from galaxy_strategy_requests where request_id=p_request_id;
 if found then
  if previous.user_id<>uid then raise exception 'ACCESS_DENIED';end if;
  if previous.strategy_id<>p_strategy or previous.targets<>canonical then raise exception 'INVALID_REQUEST';end if;
  return previous.response;
 end if;
 for t in select value from jsonb_array_elements(canonical) loop
  select * into c from galaxy_labs_connections where id=(t->>'connectionId')::uuid;
  if c.strategy_revision<>(t->>'revision')::bigint then raise exception 'STATE_CHANGED';end if;
  if c.desired_state='disconnected' then raise exception 'INVALID_STATE';end if;
  if c.expires_at is not null and c.expires_at<=clock_timestamp() then raise exception 'ACCOUNT_EXPIRED';end if;
  if p_strategy<>'ranges' and not coalesce(c.last_heartbeat_at>clock_timestamp()-interval '30 seconds'
   and c.heartbeat->'strategyControlVersion'='1'::jsonb and galaxy_strategy_heartbeat_valid(c.heartbeat)
   and c.heartbeat->>'login'=c.login and c.heartbeat->>'server'=c.server and c.heartbeat->>'symbol'=c.symbol
   and c.heartbeat->>'mode'=case when c.account_type='real' then '2' else '0' end and c.heartbeat->>'period'='5'
   and c.heartbeat->>'commandVersion'=c.version::text and c.heartbeat->'initialized'='true'::jsonb
   and c.heartbeat->'connected'='true'::jsonb,false) then raise exception 'STRATEGY_UNSUPPORTED';end if;
 end loop;
 for t in select value from jsonb_array_elements(p_targets) loop
  update galaxy_labs_connections set strategy_id=p_strategy,strategy_revision=strategy_revision+1,updated_at=clock_timestamp() where id=(t->>'connectionId')::uuid returning * into c;
  rows:=rows||jsonb_build_array(jsonb_build_object('connectionId',c.id,'strategyId',c.strategy_id,'strategyRevision',c.strategy_revision));
 end loop;
 result:=jsonb_build_object('requestId',p_request_id,'strategyId',p_strategy,'results',rows,'serverNow',clock_timestamp());
 insert into galaxy_strategy_requests(request_id,user_id,strategy_id,targets,response) values(p_request_id,uid,p_strategy,canonical,result);
 return result;
end;$$;

create or replace function public.ingest_galaxy_strategy_samples(p_id uuid,p_version bigint,p_lease_token uuid,p_samples jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare c galaxy_labs_connections;s jsonb;old jsonb;clean jsonb;counted integer:=0;strategy text;
begin
 perform pg_advisory_xact_lock(20261211,3);
 select * into c from galaxy_labs_connections where id=p_id for update;
 if not found or p_version is distinct from c.version or p_lease_token is null or p_lease_token is distinct from c.lease_token or c.lease_until is null or c.lease_until<clock_timestamp()
  or c.desired_state='disconnected' or not exists(select 1 from profiles where id=c.user_id and status='ACTIVE' and not is_guest) then return jsonb_build_object('accepted',false);end if;
 if jsonb_typeof(p_samples) is distinct from 'array' or jsonb_array_length(p_samples)>128 or octet_length(p_samples::text)>131072 then raise exception 'INVALID_REQUEST';end if;
 for s in select value from jsonb_array_elements(p_samples) loop
  if not galaxy_strategy_sample_valid(s) or (s->>'at')::bigint>extract(epoch from clock_timestamp())::bigint+60 or coalesce((s->>'resolvedAt')::bigint,0)>extract(epoch from clock_timestamp())::bigint+60 then raise exception 'INVALID_REQUEST';end if;
  clean:=jsonb_build_object('id',s->'id','groupId',s->'groupId','at',s->'at','resolvedAt',s->'resolvedAt','strategyId',s->'strategyId','policyVersion',s->'policyVersion','features',s->'features','label',s->'label','netReturnR',s->'netReturnR','reason',s->'reason');
  select sample into old from galaxy_strategy_samples where connection_id=p_id and sample_id=s->>'id';
  if found then
   if (old-array['label','resolvedAt','netReturnR','reason'])<>(clean-array['label','resolvedAt','netReturnR','reason'])
    or (old->'label'<>'null'::jsonb and (old->'label' is distinct from clean->'label' or old->'resolvedAt' is distinct from clean->'resolvedAt'))
    or (old->'netReturnR'<>'null'::jsonb and old->'netReturnR' is distinct from clean->'netReturnR') then raise exception 'INVALID_REQUEST';end if;
   update galaxy_strategy_samples set sample=clean where connection_id=p_id and sample_id=s->>'id';
  else
   insert into galaxy_strategy_samples(connection_id,sample_id,strategy_id,group_id,at,sample) values(p_id,s->>'id',s->>'strategyId',s->>'groupId',(s->>'at')::bigint,clean);counted:=counted+1;
  end if;
 end loop;
 if counted>0 then
  for strategy in select distinct value->>'strategyId' from jsonb_array_elements(p_samples) loop
   delete from galaxy_strategy_samples where (connection_id,sample_id) in (
    select connection_id,sample_id from galaxy_strategy_samples where strategy_id=strategy order by at desc,created_at desc,connection_id,sample_id offset 50000
   );
  end loop;
 end if;
 return jsonb_build_object('accepted',true,'inserted',counted);
end;$$;

create or replace function public.get_galaxy_strategy_training(p_strategy text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$declare rows jsonb;model jsonb;begin
 if p_strategy is null or p_strategy not in ('liquidity_sweep','adaptive_runner') then raise exception 'INVALID_REQUEST';end if;
 select artifact into model from galaxy_strategy_models where strategy_id=p_strategy order by version desc limit 1;
 select coalesce(jsonb_agg(sample order by at,group_id),'[]'::jsonb) into rows from (
  select * from (
   select distinct on(group_id) sample,at,group_id from galaxy_strategy_samples where strategy_id=p_strategy
   order by group_id,(sample->'label'<>'null'::jsonb) desc,(sample->'netReturnR'<>'null'::jsonb) desc,created_at,connection_id,sample_id
  ) grouped order by at desc,group_id limit 5000
 ) bounded;
 return jsonb_build_object('samples',rows,'activeModel',model);
end;$$;

create or replace function public.publish_galaxy_strategy_model(p_strategy text,p_model jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare previous galaxy_strategy_models;same galaxy_strategy_models;next_version bigint;
 train_count integer;train_zero integer;train_one integer;validation_count integer;validation_zero integer;validation_one integer;
begin
 if p_strategy is null or p_strategy not in ('liquidity_sweep','adaptive_runner') or not galaxy_strategy_model_valid(p_model) then raise exception 'INVALID_REQUEST';end if;
 if (p_model->>'trainedAt')::bigint>extract(epoch from clock_timestamp())+2 then raise exception 'INVALID_REQUEST';end if;
 perform pg_advisory_xact_lock(20261211,2);
 select * into same from galaxy_strategy_models where strategy_id=p_strategy and sha256=p_model->>'sha256';
 if found then if same.artifact<>p_model then raise exception 'INVALID_REQUEST';end if;return same.artifact;end if;
 select * into previous from galaxy_strategy_models where strategy_id=p_strategy order by version desc limit 1;
 next_version:=coalesce(previous.version,0)+1;
 if (p_model->>'version')::bigint<>next_version or (previous.version is not null and ((p_model->>'validationThrough')::bigint<=previous.validation_through or (p_model->>'trainingThrough')::bigint<previous.validation_through)) then raise exception 'STATE_CHANGED';end if;
 if previous.version is not null and p_model->'metrics'->'activeLogLoss'='null'::jsonb then raise exception 'INVALID_REQUEST';end if;
 -- Check private data provenance independently of the learner's reported metrics.
 -- Select exactly the same group representative as the bounded training fetch.
 with grouped as (
  select distinct on(group_id) sample,at from galaxy_strategy_samples where strategy_id=p_strategy
  order by group_id,(sample->'label'<>'null'::jsonb) desc,(sample->'netReturnR'<>'null'::jsonb) desc,created_at,connection_id,sample_id
 ), eligible as (
  select *,coalesce(at<=(p_model->>'trainingThrough')::bigint and (sample->>'resolvedAt')::bigint between at and (p_model->>'trainingThrough')::bigint,false) as training,
   coalesce(at>(p_model->>'trainingThrough')::bigint and (sample->>'resolvedAt')::bigint between at and (p_model->>'validationThrough')::bigint and sample->'netReturnR'<>'null'::jsonb,false) as validation
  from grouped where sample->'label' in ('0'::jsonb,'1'::jsonb)
 )
 select count(*) filter(where training),count(*) filter(where training and sample->'label'='0'::jsonb),count(*) filter(where training and sample->'label'='1'::jsonb),
  count(*) filter(where validation),count(*) filter(where validation and sample->'label'='0'::jsonb),count(*) filter(where validation and sample->'label'='1'::jsonb)
 into train_count,train_zero,train_one,validation_count,validation_zero,validation_one from eligible;
 if train_count<(p_model->>'trainSamples')::integer or train_zero<30 or train_one<30
  or validation_count<(p_model->>'validationSamples')::integer or validation_zero<10 or validation_one<10
  or (p_model->'metrics'->>'validationCostSamples')::integer>validation_count
  or (p_model->'metrics'->>'selectedCostSamples')::integer>validation_count then raise exception 'INVALID_REQUEST';end if;
 insert into galaxy_strategy_models(strategy_id,version,validation_through,sha256,artifact) values(p_strategy,next_version,(p_model->>'validationThrough')::bigint,p_model->>'sha256',p_model||jsonb_build_object('version',next_version));
 return p_model||jsonb_build_object('version',next_version);
end;$$;

-- Wrap once, so reapplying this migration never creates recursive wrappers.
do $$begin
 if to_regprocedure('public.galaxy_lab_view_before_strategy(public.galaxy_labs_connections)') is null then alter function public.galaxy_lab_view(public.galaxy_labs_connections) rename to galaxy_lab_view_before_strategy;end if;
 if to_regprocedure('public.claim_galaxy_lab_jobs_before_strategy()') is null then alter function public.claim_galaxy_lab_jobs() rename to claim_galaxy_lab_jobs_before_strategy;end if;
 if to_regprocedure('public.report_galaxy_lab_before_strategy(uuid,bigint,uuid,text,text,jsonb,boolean)') is null then alter function public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean) rename to report_galaxy_lab_before_strategy;end if;
end;$$;

create or replace function public.galaxy_strategy_heartbeat_valid(p jsonb) returns boolean
language plpgsql immutable set search_path=public,pg_temp as $$declare s jsonb:=p->'strategySignal';l jsonb:=p->'strategyLearning';k text;v jsonb;begin
 if not (p ?| array['strategyControlVersion','activeStrategyId','activeStrategyRevision','strategyStatus','strategySignal','strategyLearning']) then return true;end if;
 if not coalesce(p->'strategyControlVersion'='1'::jsonb and p->>'activeStrategyId' in ('ranges','liquidity_sweep','adaptive_runner') and galaxy_strategy_integer(p->'activeStrategyRevision')
  and p->>'strategyStatus' in ('active','pending','waiting_exposure','stale','model_invalid') and jsonb_typeof(l)='object'
  and l->>'state' in ('collecting','validated','paused') and (l->'version'='null'::jsonb or galaxy_strategy_integer(l->'version',1))
  and galaxy_strategy_integer(l->'samples',0,10000000) and galaxy_strategy_integer(l->'validationSamples',0,10000000)
  and (l->>'state'<>'validated' or (galaxy_strategy_integer(l->'version',1) and galaxy_strategy_integer(l->'samples',200,10000000) and galaxy_strategy_integer(l->'validationSamples',100,10000000))),false) then return false;end if;
 if (l-array['state','version','samples','validationSamples'])<>'{}'::jsonb then return false;end if;
 if s='null'::jsonb then return true;end if;
 if not coalesce(jsonb_typeof(s)='object' and galaxy_strategy_text(s->'id',160) and galaxy_strategy_integer(s->'at') and s->>'side' in ('BUY','SELL')
  and galaxy_strategy_text(s->'setup',80) and s->>'state' in ('candidate','executed','blocked') and galaxy_strategy_number(s->'quality',0,100)
  and jsonb_typeof(s->'components')='object' and (s->'reason'='""'::jsonb or galaxy_strategy_text(s->'reason',256))
  and (s->'modelVersion'='null'::jsonb or galaxy_strategy_integer(s->'modelVersion',1))
  and (s->'currency'='null'::jsonb or (jsonb_typeof(s->'currency')='string' and s->>'currency' ~ '^[A-Z][A-Z0-9]{2,7}$')),false) then return false;end if;
 if (s-array['id','at','side','setup','state','quality','components','entry','sl','tp','slDistance','tpDistance','estimatedLoss','currency','reason','modelVersion'])<>'{}'::jsonb then return false;end if;
 if (select count(*) from jsonb_object_keys(s->'components'))>16 then return false;end if;
 for k,v in select * from jsonb_each(s->'components') loop if k !~ '^[A-Za-z][A-Za-z0-9_]{0,39}$' or not galaxy_strategy_number(v,0,100) then return false;end if;end loop;
 foreach k in array array['entry','sl','tp','slDistance','tpDistance','estimatedLoss'] loop if not coalesce(s->k='null'::jsonb or galaxy_strategy_number(s->k,0,1000000000000),false) then return false;end if;end loop;
 return true;
exception when others then return false;end;$$;

create or replace function public.report_galaxy_lab(p_id uuid,p_version bigint,p_lease_token uuid,p_status text,p_message_code text,p_heartbeat jsonb default null,p_credentials_removed boolean default false) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$declare c galaxy_labs_connections;begin
 if p_heartbeat is not null and not galaxy_strategy_heartbeat_valid(p_heartbeat) then return jsonb_build_object('accepted',false);end if;
 if p_heartbeat ? 'strategyControlVersion' then
  select * into c from galaxy_labs_connections where id=p_id;
  if found and (p_heartbeat->>'activeStrategyRevision')::bigint>c.strategy_revision then return jsonb_build_object('accepted',false);end if;
  if p_heartbeat->'strategyLearning'->>'state'='validated' and not exists(select 1 from galaxy_strategy_models where strategy_id=p_heartbeat->>'activeStrategyId' and version=(p_heartbeat->'strategyLearning'->>'version')::bigint) then return jsonb_build_object('accepted',false);end if;
 end if;
 return report_galaxy_lab_before_strategy(p_id,p_version,p_lease_token,p_status,p_message_code,p_heartbeat,p_credentials_removed);
end;$$;

create or replace function public.galaxy_lab_view(p_row public.galaxy_labs_connections) returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare h jsonb:=p_row.heartbeat;supported boolean;fresh boolean;matched boolean;status text;learning jsonb;
begin
 supported:=coalesce(h->'strategyControlVersion'='1'::jsonb and galaxy_strategy_heartbeat_valid(h),false);
 fresh:=coalesce(p_row.status in ('active','paused') and p_row.last_heartbeat_at>clock_timestamp()-interval '15 seconds'
  and h->>'login'=p_row.login and h->>'server'=p_row.server and h->>'symbol'=p_row.symbol and h->>'commandVersion'=p_row.version::text
  and h->>'mode'=case when p_row.account_type='real' then '2' else '0' end and h->>'period'='5'
  and h->'initialized'='true'::jsonb and h->'connected'='true'::jsonb,false);
 matched:=coalesce(h->>'activeStrategyId'=p_row.strategy_id and h->>'activeStrategyRevision'=p_row.strategy_revision::text,false);
 status:=case when not supported then 'unsupported' when not fresh then 'stale' when h->>'strategyStatus' in ('waiting_exposure','stale','model_invalid') then h->>'strategyStatus' when not matched then 'pending' else h->>'strategyStatus' end;
 learning:=case when supported and fresh and matched then h->'strategyLearning' else jsonb_build_object('state','collecting','version',null,'samples',0,'validationSamples',0) end;
 return galaxy_lab_view_before_strategy(p_row)||jsonb_build_object('strategyId',p_row.strategy_id,'strategyRevision',p_row.strategy_revision,
  'activeStrategyId',case when supported then h->'activeStrategyId' else 'null'::jsonb end,'activeStrategyRevision',case when supported then h->'activeStrategyRevision' else 'null'::jsonb end,
  'strategySupported',supported,'strategyStatus',status,'strategySignal',case when supported and fresh and matched then h->'strategySignal' else 'null'::jsonb end,'strategyLearning',learning);
end;$$;

create or replace function public.claim_galaxy_lab_jobs() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$declare result jsonb;rows jsonb;begin
 result:=claim_galaxy_lab_jobs_before_strategy();
 select coalesce(jsonb_agg(j.value||jsonb_build_object('strategyId',c.strategy_id,'strategyRevision',c.strategy_revision,'strategyModel',(select artifact from galaxy_strategy_models where strategy_id=c.strategy_id order by version desc limit 1)) order by c.slot),'[]'::jsonb)
 into rows from jsonb_array_elements(result->'jobs') j join galaxy_labs_connections c on c.id::text=j.value->>'id';
 return result||jsonb_build_object('jobs',rows);
end;$$;

-- Helpers, wrapper originals, samples and models are never exposed through member/anonymous RPCs.
revoke all on function public.galaxy_strategy_number(jsonb,numeric,numeric),public.galaxy_strategy_integer(jsonb,numeric,numeric),public.galaxy_strategy_text(jsonb,integer),public.galaxy_strategy_vector(jsonb,numeric,numeric),public.galaxy_strategy_sample_valid(jsonb),public.galaxy_strategy_model_valid(jsonb),public.galaxy_strategy_heartbeat_valid(jsonb),public.galaxy_lab_view_before_strategy(public.galaxy_labs_connections),public.claim_galaxy_lab_jobs_before_strategy(),public.report_galaxy_lab_before_strategy(uuid,bigint,uuid,text,text,jsonb,boolean),public.galaxy_lab_view(public.galaxy_labs_connections),public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean),public.set_galaxy_lab_strategies(uuid,text,jsonb),public.ingest_galaxy_strategy_samples(uuid,bigint,uuid,jsonb),public.get_galaxy_strategy_training(text),public.publish_galaxy_strategy_model(text,jsonb) from public,anon,authenticated;
grant execute on function public.set_galaxy_lab_strategies(uuid,text,jsonb) to authenticated;
grant execute on function public.claim_galaxy_lab_jobs(),public.report_galaxy_lab(uuid,bigint,uuid,text,text,jsonb,boolean),public.ingest_galaxy_strategy_samples(uuid,bigint,uuid,jsonb),public.get_galaxy_strategy_training(text),public.publish_galaxy_strategy_model(text,jsonb) to service_role;
notify pgrst,'reload schema';

-- Integrated migration: 20261211020000_galaxy_labs_protected_account_error.sql
-- Report a valid but protected VPS identity separately from a malformed account number.
-- Preserve the broker, membership, capacity, encryption and duplicate-EA guards verbatim.
do $$declare definition text;patched text;begin
 select pg_get_functiondef('public.reserve_galaxy_lab(uuid,text,text,text,text,text,text,text)'::regprocedure) into definition;
 if position('OWNER_ACCOUNT_PROTECTED' in definition)=0 then
  patched:=replace(definition,
   $old$if p_login is null or p_login !~ '^[1-9][0-9]{0,17}$' or exists(select 1 from galaxy_labs_protected_accounts where login=p_login) then raise exception 'INVALID_LOGIN';end if;$old$,
   $new$if p_login is null or p_login !~ '^[1-9][0-9]{0,17}$' then raise exception 'INVALID_LOGIN';end if;
 if exists(select 1 from galaxy_labs_protected_accounts where login=p_login) then raise exception 'OWNER_ACCOUNT_PROTECTED';end if;$new$);
  if patched=definition then raise exception 'PROTECTED_ACCOUNT_GUARD_NOT_FOUND';end if;
  execute patched;
 end if;
end;$$;
notify pgrst,'reload schema';

-- Bound operational metadata, preserving business records and live scheduling.
begin;

create or replace function public.cleanup_galaxy_cron_history(p_limit integer default 20000) returns integer
language plpgsql security definer set search_path=pg_catalog,pg_temp as $$
declare removed integer;
begin
  -- Never prune in-flight rows or another database/operator's history.
  with expired as (
    select runid from cron.job_run_details
    where username=current_user and database=current_database()
      and ((status='succeeded' and end_time<now()-interval '24 hours')
        or (status='failed' and end_time<now()-interval '14 days'))
    -- Reuse cron's primary key; adding an index to a near-full database would
    -- temporarily increase the very storage pressure this migration addresses.
    order by runid limit greatest(1,least(coalesce(p_limit,20000),20000))
    for update skip locked
  )
  delete from cron.job_run_details d using expired e where d.runid=e.runid;
  get diagnostics removed=row_count;
  return removed;
end; $$;
revoke all on function public.cleanup_galaxy_cron_history(integer) from public,anon,authenticated;
grant execute on function public.cleanup_galaxy_cron_history(integer) to service_role;

-- One fenced dispatcher covers the entire bounded Telegram drain. Job leases
-- remain the authority for individual sends; first delivery still runs inline.
alter table public.scanner_telegram_settings add column if not exists dispatch_id uuid;
create or replace function public.dispatch_scanner_telegram() returns void
language plpgsql security definer set search_path=public,vault,net,pg_temp as $$
declare v_url text; v_secret text; v_dispatch uuid:=gen_random_uuid();
begin
  if not exists(select 1 from public.scanner_telegram_settings where id and enabled
    and dispatch_until<=now() and next_send_at<=now()) then return; end if;
  if not exists(select 1 from public.scanner_telegram_jobs where state='pending' and attempts<8
    and expires_at>now() and next_attempt_at<=now() and leased_until<=now()) then return; end if;
  select decrypted_secret into v_url from vault.decrypted_secrets where name='galaxy_telegram_dispatch_url' limit 1;
  select decrypted_secret into v_secret from vault.decrypted_secrets where name='galaxy_telegram_dispatch_secret' limit 1;
  if v_url is null or v_secret is null then return; end if;
  update public.scanner_telegram_settings set dispatch_until=now()+interval '35 seconds',dispatch_id=v_dispatch
    where id and enabled and dispatch_until<=now() and next_send_at<=now();
  if not found then return; end if;
  perform net.http_post(url:=v_url,headers:=jsonb_build_object('Content-Type','application/json','x-galaxy-telegram-secret',v_secret),
    body:=jsonb_build_object('dispatchId',v_dispatch),timeout_milliseconds:=30000);
exception when others then
  -- Failure of delivery infrastructure must not roll back a committed event.
  return;
end; $$;

create or replace function public.release_scanner_telegram_dispatch(p_dispatch_id uuid) returns boolean
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  update public.scanner_telegram_settings set dispatch_until='-infinity',dispatch_id=null
    where id and dispatch_id=p_dispatch_id;
  return found;
end; $$;
revoke all on function public.release_scanner_telegram_dispatch(uuid) from public,anon,authenticated;
grant execute on function public.release_scanner_telegram_dispatch(uuid) to service_role;

-- Existing one-second retries and immediate event delivery stay in place.
select cron.schedule('galaxy-operational-retention','*/10 * * * *','select public.cleanup_galaxy_cron_history();');
notify pgrst,'reload schema';
commit;

-- Keep the one-second retry cadence only while the outbox needs it. Inserts
-- wake the existing job transactionally; no extra polling service is needed.
begin;
create or replace function public.sync_scanner_telegram_retry() returns void
language plpgsql security definer set search_path=pg_catalog,pg_temp as $$
declare retry_needed boolean; retry_job bigint;
begin
  -- Use the same first lock as claim_scanner_telegram_job. Never introduce
  -- an advisory-lock -> settings-lock inversion with the existing claimant.
  perform 1 from public.scanner_telegram_settings where id for update;
  if not found then return; end if;
  select jobid into retry_job from cron.job where jobname='galaxy-scanner-telegram';
  if retry_job is null then return; end if;
  retry_needed:=exists(select 1 from public.scanner_telegram_settings where id and enabled)
    and exists(select 1 from public.scanner_telegram_jobs
      where state='pending' and attempts<8 and expires_at>now());
  if exists(select 1 from cron.job where jobid=retry_job and active is distinct from retry_needed) then
    perform cron.alter_job(retry_job,active:=retry_needed);
  end if;
end; $$;

create or replace function public.wake_scanner_telegram_retry() returns trigger
language plpgsql security definer set search_path=pg_catalog,pg_temp as $$
begin
  perform public.sync_scanner_telegram_retry();
  return null;
end; $$;
revoke all on function public.sync_scanner_telegram_retry(),public.wake_scanner_telegram_retry() from public,anon,authenticated;
grant execute on function public.sync_scanner_telegram_retry() to service_role;

drop trigger if exists scanner_telegram_retry_demand on public.scanner_telegram_jobs;
-- Do not run on job UPDATE: the claimant already locks settings first, while
-- acknowledgements lock their job first. The next retry tick puts an empty
-- queue to sleep, without creating a job-lock -> settings-lock inversion.
create trigger scanner_telegram_retry_demand after insert on public.scanner_telegram_jobs
  for each statement execute function public.wake_scanner_telegram_retry();
drop trigger if exists scanner_telegram_retry_enabled on public.scanner_telegram_settings;
create trigger scanner_telegram_retry_enabled after update of enabled on public.scanner_telegram_settings
  for each statement execute function public.wake_scanner_telegram_retry();

-- Even an abandoned/expired final job must put the scheduler back to sleep.
-- The wrapper retains the dispatch lease, rate limit, and transport behavior.
do $$begin
 if to_regprocedure('public.dispatch_scanner_telegram_before_demand()') is null then
  alter function public.dispatch_scanner_telegram() rename to dispatch_scanner_telegram_before_demand;
 end if;
end; $$;
create or replace function public.dispatch_scanner_telegram() returns void
language plpgsql security definer set search_path=pg_catalog,pg_temp as $$
begin
  perform public.sync_scanner_telegram_retry();
  perform public.dispatch_scanner_telegram_before_demand();
end; $$;
revoke all on function public.dispatch_scanner_telegram(),public.dispatch_scanner_telegram_before_demand() from public,anon,authenticated;
grant execute on function public.dispatch_scanner_telegram() to service_role;
select public.sync_scanner_telegram_retry();
notify pgrst,'reload schema';
commit;
