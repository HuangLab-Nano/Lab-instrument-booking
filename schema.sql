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
-- 2026-12-15  Co-booking: instruments.books_with and bookings.parent_id.
--             Booking an instrument that needs another one books both at
--             once; the linked booking is cancelled with its parent.
--             Owners are shown on the page for any instrument that has one.
--             Same person (same typed name) booking several of them at
--             overlapping times shares one linked booking covering the union.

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
-- Co-booking (added 2026-12-15). Some instruments only work together
-- with another one (the lifetime module, CW lasers and trap-depth stage
-- all run through the Horiba spectrofluorometer). instruments.books_with
-- names that instrument; booking the first one books it too, for the same
-- time, in the same transaction, so either both bookings are saved or
-- neither is. The linked booking carries parent_id; it is cancelled with
-- its parent and cannot be cancelled on its own. Bookings cannot be
-- edited (only status and cancelled_by are writable), so there is no
-- edit case to follow.
-- ------------------------------------------------------------------
alter table instruments add column if not exists books_with text references instruments(id) on delete set null;
alter table bookings add column if not exists parent_id bigint references bookings(id) on delete cascade;
create index if not exists bookings_parent on bookings (parent_id) where parent_id is not null;

-- Co-booking v2 (2026-12-15): instruments that need the same instrument
-- (books_with) and are booked by the same person at overlapping or
-- touching times share ONE linked booking on it, covering the union of
-- their times. A direct booking on that instrument, or a linked one under
-- another name, still blocks. When a dependent booking is cancelled the
-- linked booking shrinks, splits or is cancelled so it covers exactly what
-- the remaining dependent bookings need. "Same person" = same name typed
-- on the page, ignoring case and surrounding spaces.
create or replace function public.cobook_sync(req text, who text, check_new boolean, actor text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  iv record; ch record; c record;
  req_name text;
  s_arr timestamptz[] := '{}'; e_arr timestamptz[] := '{}';
  p_arr bigint[] := '{}'; n_arr text[] := '{}';
  k int; keep_id bigint;
begin
  select i.name || coalesce(' (' || nullif(i.vendor_model, '') || ')', '') into req_name
    from public.instruments i where i.id = req;
  if check_new and exists (select 1 from public.issues s where s.instrument_id = req
                            and s.kind = 'fault' and s.cleared_at is null) then
    raise exception 'This instrument needs the %, which is out of service until its fault report is cleared.', req_name
      using errcode = 'P0001';
  end if;

  for iv in
    with p as (
      select b.id, b.starts_at s, b.ends_at e, i.name
        from public.bookings b join public.instruments i on i.id = b.instrument_id
       where i.books_with = req and b.status = 'active' and b.parent_id is null
         and lower(btrim(b.booked_by)) = lower(btrim(who))),
    g as (select p.*, case when s <= max(e) over (order by s, e rows between unbounded preceding and 1 preceding)
                           then 0 else 1 end as brk from p),
    h as (select g.*, sum(brk) over (order by s, e) grp from g)
    select min(s) s, max(e) e, min(id) pid, string_agg(distinct name, ', ' order by name) names
      from h group by grp order by 1
  loop
    select b.booked_by, b.starts_at, b.ends_at into c from public.bookings b
     where b.instrument_id = req and b.status = 'active'
       and tstzrange(b.starts_at, b.ends_at, '[)') && tstzrange(iv.s, iv.e, '[)')
       and not (b.parent_id is not null and lower(btrim(b.booked_by)) = lower(btrim(who)))
     order by b.starts_at limit 1;
    if found then
      raise exception 'This instrument needs the %, which % has booked from % to %. Pick another slot.',
        req_name, c.booked_by,
        to_char(c.starts_at at time zone 'America/Toronto', 'Mon FMDD HH24:MI'),
        to_char(c.ends_at at time zone 'America/Toronto', 'Mon FMDD HH24:MI')
        using errcode = 'P0001';
    end if;
    s_arr := s_arr || iv.s; e_arr := e_arr || iv.e; p_arr := p_arr || iv.pid; n_arr := n_arr || iv.names;
  end loop;

  -- linked bookings no remaining dependent booking needs
  update public.bookings b set status = 'cancelled', cancelled_by = coalesce(actor, 'auto')
   where b.instrument_id = req and b.status = 'active' and b.parent_id is not null
     and lower(btrim(b.booked_by)) = lower(btrim(who))
     and not exists (select 1 from unnest(s_arr, e_arr) u(s, e)
                      where tstzrange(u.s, u.e, '[)') && tstzrange(b.starts_at, b.ends_at, '[)'));

  for k in 1 .. coalesce(array_length(s_arr, 1), 0) loop
    keep_id := null;
    for ch in
      select b.id from public.bookings b
       where b.instrument_id = req and b.status = 'active' and b.parent_id is not null
         and lower(btrim(b.booked_by)) = lower(btrim(who))
         and tstzrange(b.starts_at, b.ends_at, '[)') && tstzrange(s_arr[k], e_arr[k], '[)')
       order by b.id
    loop
      if keep_id is null then keep_id := ch.id;
      else
        update public.bookings set status = 'cancelled', cancelled_by = 'merged into #' || keep_id where id = ch.id;
      end if;
    end loop;
    if keep_id is null then
      insert into public.bookings (instrument_id, starts_at, ends_at, booked_by, purpose, user_type, user_org, parent_id)
      select req, s_arr[k], e_arr[k], b.booked_by, 'Booked with ' || n_arr[k], b.user_type, b.user_org, b.id
        from public.bookings b where b.id = p_arr[k];
    else
      update public.bookings b set starts_at = s_arr[k], ends_at = e_arr[k], parent_id = p_arr[k],
             purpose = 'Booked with ' || n_arr[k]
       where b.id = keep_id
         and (b.starts_at, b.ends_at, b.parent_id, coalesce(b.purpose, ''))
             is distinct from (s_arr[k], e_arr[k], p_arr[k], 'Booked with ' || n_arr[k]);
    end if;
  end loop;
end $$;

create or replace function public.bookings_link_guard() returns trigger
language plpgsql set search_path = '' as $$
declare pname text;
begin
  if pg_trigger_depth() > 1 then return new; end if;   -- changes made by the co-booking itself
  if tg_op = 'INSERT' then
    new.parent_id := null;   -- only the co-booking may create linked bookings
    return new;
  end if;
  new.parent_id := old.parent_id;
  if old.parent_id is not null and old.status = 'active' and new.status = 'cancelled' then
    raise exception 'This booking was made together with % booking(s). Cancel those and this one follows.',
      coalesce(replace(old.purpose, 'Booked with ', ''), 'linked')
      using errcode = 'P0001';
  end if;
  return new;
end $$;

create or replace function public.bookings_cobook() returns trigger
language plpgsql security definer set search_path = '' as $$
declare req text;
begin
  if new.status <> 'active' or new.parent_id is not null then return null; end if;
  select i.books_with into req from public.instruments i where i.id = new.instrument_id;
  if req is not null then perform public.cobook_sync(req, new.booked_by, true, null); end if;
  return null;
end $$;

create or replace function public.bookings_cascade_cancel() returns trigger
language plpgsql security definer set search_path = '' as $$
declare req text;
begin
  if old.status = 'active' and new.status = 'cancelled' and new.parent_id is null then
    select i.books_with into req from public.instruments i where i.id = new.instrument_id;
    if req is not null then perform public.cobook_sync(req, new.booked_by, false, new.cancelled_by); end if;
  end if;
  return null;
end $$;


drop trigger if exists bookings_link_guard on bookings;
create trigger bookings_link_guard before insert or update on bookings
  for each row execute function public.bookings_link_guard();
drop trigger if exists bookings_cobook on bookings;
create trigger bookings_cobook after insert on bookings
  for each row execute function public.bookings_cobook();
drop trigger if exists bookings_cascade_cancel on bookings;
create trigger bookings_cascade_cancel after update of status on bookings
  for each row execute function public.bookings_cascade_cancel();

revoke all on function public.cobook_sync(text, text, boolean, text), public.bookings_link_guard(),
  public.bookings_cobook(), public.bookings_cascade_cancel() from public, anon, authenticated;

-- ------------------------------------------------------------------
-- Instrument list. Edit these rows in the Supabase Table Editor later:
-- add a row to add an instrument, untick 'active' to retire one.
-- Stages used for colours: Synthesis, Processing, Colloid & Surface,
-- Optical & Photophysics, Stimulus & Application.
-- ------------------------------------------------------------------
-- (instrument insert lines go here)
