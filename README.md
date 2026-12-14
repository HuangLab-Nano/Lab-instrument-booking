# Lab instrument booking

A booking page for the Huang Lab's shared instruments. One static page served by
GitHub Pages, with a Supabase database behind it.

- **Shared lab sign-in.** Nothing shows until someone signs in with the lab account.
- **No double bookings.** A Postgres exclusion constraint refuses overlapping bookings for
  the same instrument, even if two people press Book at the same moment.
- **Nothing to maintain.** No framework, no build step, no packages. The page talks to
  Supabase with plain `fetch`.
- **Usage report.** Hours, sessions and people per instrument for any date range, split into
  internal and external users with their organizations (for NSERC RTI), with a CSV download.
  Cancelled bookings are kept as records, never deleted.

## Files

| File | What it is |
| --- | --- |
| `index.html` | The whole page |
| `config.js` | The Supabase project URL and publishable key (the only file you edit) |
| `schema.sql` | Run once in the Supabase SQL Editor to create the tables and rules |
| `instruments.sql` | Not in this repository: the instrument list, kept private because it names lab members |
| `SETUP.md` | Step-by-step setup, the lab account, and changing the password |
| `.nojekyll` | Tells GitHub Pages to serve the files as they are |

Start with [SETUP.md](SETUP.md).

Never commit a Supabase secret key or service_role key, or the lab password.
