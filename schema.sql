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
-- 2026-12-15  Manual links on instruments (instruments.manuals). Fault and
--             warning reports (issues table): anyone signed in can report or
--             clear one, nobody can edit or delete it afterwards, and an open
--             fault stops new bookings on that instrument. Owners are shown on
--             the page only for tier 4 platforms.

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
-- Manual links and fault / warning reports (added 2026-12-15).
--   instruments.manuals  list of {"label": ..., "url": "https://..."} shown
--                        on the card. Only https links are displayed.
--   issues               one row per report. kind 'fault' = out of service,
--                        'warning' = usable with care. Clearing fills in
--                        cleared_by, clear_note and cleared_at; the report
--                        itself is never edited or deleted, so the history
--                        can be downloaded later as a complete record.
-- ------------------------------------------------------------------
alter table instruments add column if not exists manuals jsonb not null default '[]'::jsonb;

create table if not exists issues (
  id            bigserial primary key,
  instrument_id text not null references instruments(id) on delete cascade,
  kind          text not null,
  description   text not null,
  reported_by   text not null,
  reported_at   timestamptz not null default now(),
  cleared_at    timestamptz,
  cleared_by    text,
  clear_note    text,
  constraint kind_valid       check (kind in ('fault','warning')),
  constraint description_set  check (length(btrim(description)) > 0),
  constraint reporter_set     check (length(btrim(reported_by)) > 0)
);
create index if not exists issues_open on issues (instrument_id) where cleared_at is null;
create index if not exists issues_time on issues (reported_at);

create or replace function public.issues_guard() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    new.reported_at := now();
    new.cleared_at  := null;
    new.cleared_by  := null;
    new.clear_note  := null;
  else
    if old.cleared_at is not null then
      raise exception 'This report was already cleared.' using errcode = 'P0001';
    end if;
    if new.cleared_by is null or btrim(new.cleared_by) = '' then
      raise exception 'Type your name to clear a report.' using errcode = 'P0001';
    end if;
    new.id := old.id; new.instrument_id := old.instrument_id; new.kind := old.kind;
    new.description := old.description; new.reported_by := old.reported_by;
    new.reported_at := old.reported_at;
    new.cleared_at  := now();
  end if;
  return new;
end $$;
drop trigger if exists issues_guard on issues;
create trigger issues_guard before insert or update on issues
  for each row execute function public.issues_guard();

create or replace function public.bookings_fault_block() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.status = 'active' and exists (
       select 1 from public.issues i
        where i.instrument_id = new.instrument_id
          and i.kind = 'fault' and i.cleared_at is null) then
    raise exception 'This instrument is out of service until its fault report is cleared.'
      using errcode = 'P0001';
  end if;
  return new;
end $$;
drop trigger if exists bookings_fault_block on bookings;
create trigger bookings_fault_block before insert on bookings
  for each row execute function public.bookings_fault_block();

alter table issues enable row level security;
drop policy if exists read_issues  on issues;
drop policy if exists make_issues  on issues;
drop policy if exists clear_issues on issues;
create policy read_issues  on issues for select to authenticated using (true);
create policy make_issues  on issues for insert to authenticated with check (cleared_at is null);
create policy clear_issues on issues for update to authenticated using (cleared_at is null) with check (true);

revoke all on issues from anon, authenticated;
revoke all on sequence issues_id_seq from anon, authenticated;
grant select, insert on issues to authenticated;
grant update (cleared_by, clear_note) on issues to authenticated;
grant usage on sequence issues_id_seq to authenticated;
revoke all on function public.issues_guard(), public.bookings_fault_block() from public, anon, authenticated;

-- ------------------------------------------------------------------
-- Instrument list. Edit these rows in the Supabase Table Editor later:
-- add a row to add an instrument, untick 'active' to retire one.
-- Stages used for colours: Synthesis, Processing, Colloid & Surface,
-- Optical & Photophysics, Stimulus & Application.
-- ------------------------------------------------------------------
-- (instrument insert lines go here)
