-- TinyTimer Supabase Schema
-- Run this in your Supabase Dashboard -> SQL Editor

create extension if not exists "pgcrypto";

create table if not exists public.sessions (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users (id) on delete cascade,
    session_date date not null,
    started_at timestamptz not null,
    ended_at timestamptz not null,
    total_seconds integer not null check (total_seconds >= 0),
    created_at timestamptz not null default now()
);

create index if not exists idx_sessions_user_date
    on public.sessions (user_id, session_date desc, started_at desc);

create table if not exists public.activity_segments (
    id uuid primary key default gen_random_uuid(),
    session_id uuid not null references public.sessions (id) on delete cascade,
    user_id uuid not null references auth.users (id) on delete cascade,
    app_name text not null,
    domain text,
    tab_title text,
    label text not null,
    started_at timestamptz not null,
    ended_at timestamptz not null,
    duration_seconds integer not null check (duration_seconds >= 0),
    created_at timestamptz not null default now()
);

create index if not exists idx_segments_session
    on public.activity_segments (session_id, started_at asc);

create index if not exists idx_segments_user_started
    on public.activity_segments (user_id, started_at desc);

-- Row Level Security: users can only read/write their own rows
alter table public.sessions enable row level security;
alter table public.activity_segments enable row level security;

drop policy if exists "Users can view own sessions" on public.sessions;
create policy "Users can view own sessions"
    on public.sessions for select
    using ((select auth.uid()) = user_id);

drop policy if exists "Users can insert own sessions" on public.sessions;
create policy "Users can insert own sessions"
    on public.sessions for insert
    with check ((select auth.uid()) = user_id);

drop policy if exists "Users can update own sessions" on public.sessions;
create policy "Users can update own sessions"
    on public.sessions for update
    using ((select auth.uid()) = user_id)
    with check ((select auth.uid()) = user_id);

drop policy if exists "Users can delete own sessions" on public.sessions;
create policy "Users can delete own sessions"
    on public.sessions for delete
    using ((select auth.uid()) = user_id);

drop policy if exists "Users can view own segments" on public.activity_segments;
create policy "Users can view own segments"
    on public.activity_segments for select
    using ((select auth.uid()) = user_id);

drop policy if exists "Users can insert own segments" on public.activity_segments;
create policy "Users can insert own segments"
    on public.activity_segments for insert
    with check ((select auth.uid()) = user_id);

drop policy if exists "Users can delete own segments" on public.activity_segments;
create policy "Users can delete own segments"
    on public.activity_segments for delete
    using ((select auth.uid()) = user_id);
