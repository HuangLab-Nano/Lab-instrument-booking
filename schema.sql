-- Huang Lab instrument booking: run this ONCE in the Supabase SQL editor.
-- Safe to re-run; it recreates the instrument list but keeps bookings.
--
-- This file holds the tables and rules only. The instrument list is loaded
-- separately (instruments.sql, kept out of this public repository because it
-- names lab members), or added by hand in the Supabase Table Editor.
--
-- CHANGE LOG
-- 2026-08-16  Internal / external user dimension for NSERC RTI availability
--             reporting: bookings.user_type ('internal' | 'external') and
--             bookings.user_org. Update grant narrowed to the two columns
--             cancelling touches.
-- 2026-12-14  Moved to GitHub Pages behind one shared lab sign-in: every
--             table now answers only to signed-in users; visitors get nothing.

create extension if not exists btree_gist;

create table if not exists instruments (
  id            text primary key,
  name          text not null,
  stage         text not null,
  sort          int  not null default 0,
  vendor_model  text,
  tier          int  not null default 1,
  owner         text,
  hazard        text,
  session_note  text,
  default_min   int  not null default 120,
  what          text,
  plan          text,
  active        boolean not null default true
);

create table if not exists bookings (
  id            bigserial primary key,
  instrument_id text not null references instruments(id) on delete cascade,
  starts_at     timestamptz not null,
  ends_at       timestamptz not null,
  booked_by     text not null,
  purpose       text,
  user_type     text not null default 'internal',
  user_org      text,
  status        text not null default 'active',
  cancelled_by  text,
  created_at    timestamptz not null default now(),
  constraint ends_after_start check (ends_at > starts_at),
  constraint status_valid    check (status in ('active','cancelled')),
  constraint user_type_valid check (user_type in ('internal','external'))
);

-- Internal / external user dimension (added 2026-08-16).
-- NSERC RTI scores how available the equipment is to users beyond the
-- holder's own group, so every booking records which kind of user it was.
--   user_type  'internal' = Huang Lab member
--              'external' = anyone else: another U of T group, another
--                           institution, industry, a visiting scholar
--   user_org   home institution or company, for external users
-- Run separately from the create table above so that a database created
-- before this change picks the columns up on a re-run, keeping every booking.
alter table bookings add column if not exists user_type text not null default 'internal';
alter table bookings add column if not exists user_org  text;
alter table bookings drop constraint if exists user_type_valid;
alter table bookings add  constraint user_type_valid check (user_type in ('internal','external'));
create index if not exists bookings_usertype on bookings (user_type);

-- THE important line. Postgres physically refuses to store two overlapping
-- active bookings for the same instrument, so a double booking cannot exist
-- even if two people press Book at the same instant.
alter table bookings drop constraint if exists no_overlap;
alter table bookings add constraint no_overlap exclude using gist (
  instrument_id with =,
  tstzrange(starts_at, ends_at, '[)') with &&
) where (status = 'active');

create index if not exists bookings_lookup on bookings (instrument_id, starts_at);

-- Only someone signed in with the shared lab account can read, book or
-- cancel. Visitors who are not signed in get nothing, even though the page
-- itself is public. Every booking still carries the name typed on the page.
-- Cancelling sets a flag rather than deleting, so the usage log stays complete.
alter table instruments enable row level security;
alter table bookings    enable row level security;
drop policy if exists read_instruments on instruments;
drop policy if exists read_bookings    on bookings;
drop policy if exists make_bookings    on bookings;
drop policy if exists cancel_bookings  on bookings;
create policy read_instruments on instruments for select to authenticated using (true);
create policy read_bookings    on bookings    for select to authenticated using (true);
create policy make_bookings    on bookings    for insert to authenticated with check (true);
create policy cancel_bookings  on bookings    for update to authenticated using (true) with check (true);

-- Table access for the page. Supabase projects created after May 2026 no
-- longer expose new tables automatically, and older projects expose them to
-- everyone, so both cases are set explicitly here. Signed-in users can read
-- both tables, add bookings, and change only the two columns cancelling uses,
-- so nobody can rewrite a booking's times, name or user type afterwards. The
-- usage log is evidence in a grant application, so its history stays hard to edit.
revoke all on instruments, bookings from anon, authenticated;
revoke all on sequence bookings_id_seq from anon, authenticated;
grant usage on schema public to authenticated;
grant select on instruments to authenticated;
grant select, insert on bookings to authenticated;
grant update (status, cancelled_by) on bookings to authenticated;
grant usage on sequence bookings_id_seq to authenticated;

-- ------------------------------------------------------------------
-- Instrument list. Edit these rows in the Supabase Table Editor later:
-- add a row to add an instrument, untick 'active' to retire one.
-- Stages used for colours: Synthesis, Processing, Colloid & Surface,
-- Optical & Photophysics, Stimulus & Application.
-- ------------------------------------------------------------------
-- (instrument insert lines go here)
