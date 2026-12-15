# Instrument booking — setup (GitHub Pages + Supabase)

About twenty minutes, then nothing to maintain.

**Supabase** stores the instruments and bookings and checks the lab password.
**GitHub Pages** serves the page. Both free tiers are far beyond what the lab needs.

The page itself is public, but it shows nothing until someone signs in with the
shared lab account. Without that sign-in the database refuses every read and write.

---

## 1. Create the database

1. Go to **supabase.com**, sign up, and create a new project. A Canadian or US-East
   region is fine. Save the database password somewhere; you will not need it here.
2. Wait about two minutes for the project to finish setting up.
3. Open **SQL Editor** in the left sidebar and click **New query**.
4. Open `schema.sql`, copy all of it, paste it in, and press **Run**.
5. Click **New query** again, paste in all of `instruments.sql`, and press **Run**.
   That file is kept outside this repository because it names lab members.

The first file creates the two tables, adds the rule that makes double booking
impossible, and locks both tables to signed-in users. The second loads the 27
instruments. Each should end with "Success. No rows returned".

## 2. Create the shared lab account

1. In Supabase open **Authentication → Users**, then **Add user → Create new user**.
2. Enter an email address for the lab account (a lab or group mailbox works well;
   it only needs to be a valid address) and choose the lab password.
3. Tick **Auto Confirm User** and press **Create user**.
4. Open **Authentication → Sign In / Providers** and turn **off**
   **Allow new users to sign up**, then save.

Step 4 matters. While sign-ups are on, anyone who finds the page could create their
own account and get in. With them off, the lab account is the only way in.

Share the email address and password with the lab the same way you share the link.
Do not write the password into any file in this repository.

## 3. Connect the page to the database

In Supabase open **Project Settings → API Keys** and copy:

- the **Project URL**, which looks like `https://abcdefghijkl.supabase.co`
  (also shown in the **Connect** dialog)
- the **Publishable key**, which starts with `sb_publishable_`

In the GitHub repository, open `config.js`, click the pencil icon, paste the two values
between the quotes, and press **Commit changes**:

```js
window.SUPABASE_URL = "https://abcdefghijkl.supabase.co";
window.SUPABASE_KEY = "sb_publishable_...";
```

> The publishable key is designed to be public. On its own it gets nothing, because the
> tables only answer to the signed-in lab account. Never paste a **secret** key
> (`sb_secret_...`) or the old **service_role** key into this file.

## 4. Turn on GitHub Pages

1. In the repository open **Settings → Pages**.
2. Under **Build and deployment**, set **Source** to **Deploy from a branch**, pick
   **main** and **/ (root)**, and press **Save**.
3. After a minute or two the page is live at
   `https://<your-github-name>.github.io/<repository-name>/`.

On a free GitHub plan, Pages only works for a **public** repository. Public means anyone
can read the page's code, `config.js` included; it does not expose any bookings or
instruments, which stay behind the lab sign-in in Supabase. Keep the full `schema.sql`
with the instrument list and people's names out of a public repository.
A private repository with Pages needs a paid GitHub plan.

## 5. Share it

Paste the link into the lab's Teams channel and pin the message, together with the lab
account and password (or share the password separately). People can also add the link as
a **Website** tab in Teams.

---

## Using it

Sign in once with the lab account. The browser stays signed in until someone presses
**Sign out** or the lab head changes the password.

Type your name at the top, and choose **Huang Lab member** or **External user**. External
users also type their institution or company. The browser remembers all three. Then pick a start time and a length
on any instrument and press **Book**.

If someone already has that instrument for part of that time, the booking is refused with
a message. The database enforces this, so it holds even if two people press Book in the
same second.

Your own bookings are highlighted with a **Cancel** button. Cancelling frees the slot at
once but keeps the record, so the usage report stays accurate.

## Changing the lab password

Only the lab head changes the password, from the Supabase dashboard. The booking page has
no button for it, so a lab member cannot lock everyone else out by accident. Do this when
someone leaves the lab, or whenever the password may have spread.

1. Sign in to the Supabase dashboard (the lab head signs in with GitHub) and open the
   project.
2. Go to **Authentication → Users**, open the lab account and delete it. Bookings are not
   tied to the account, so nothing is lost. Every browser is signed out within the hour,
   once its current sign-in expires.
3. **Add user → Create new user** with the same email, the new password and
   **Auto confirm user** ticked.

Share the new password with the lab.

If browsers are still signed in after a password change made some other way, run this in
the **SQL Editor** to sign every browser out:

```sql
delete from auth.sessions
where user_id = (select id from auth.users where email = 'LAB-ACCOUNT-EMAIL');
```

Replace `LAB-ACCOUNT-EMAIL` with the lab account's address. Browsers already open can keep
working for up to an hour, until their sign-in expires.

## Changing the instrument list

In Supabase, open **Table Editor → instruments**. It behaves like a spreadsheet.

- **Add an instrument**: insert a row. Only `id`, `name` and `stage` are required. Use a
  `stage` that already exists so it lands in the right group.
- **Retire one**: untick `active`. It disappears from the page but its history is kept.
- **Change a tier, owner or description**: edit the cell. The owner shows on the page as
  "Ask ..." only for tier 4 platforms.
- **Add a manual link**: edit `manuals`, a list such as
  `[{"label": "Operating manual (maker)", "url": "https://..."}]`. Only https links show.

What the tiers mean (shown on the page too): 1 = lab induction is enough; 2 = training
before first use; 3 = expensive, complex or hazardous, trained and signed-off users only;
4 = integrated platform, talk to its owner first.

No code and no redeploy. Refresh the page and it is there.

## Problem reports

Every instrument card has **Report a problem**. Pick **Out of service** (do not use) or
**Warning** (usable with care) and describe it; the name at the top is recorded. An
out-of-service instrument shows a red banner and cannot be booked until the report is
cleared; the database refuses the booking even if the page is out of date. A warning shows
an amber banner and booking stays open.

Once it is fixed, anyone signed in presses **Mark fixed**, optionally says what was done,
and confirms. Their name and the time are recorded. Reports are never edited or deleted.

## Records and downloads

Press **Records**. Pick a date range and an instrument, or leave them empty for
everything, then **Show**, **Download bookings CSV** (every booking, cancelled ones
included, with who cancelled) or **Download problem reports CSV** (every report with who
cleared it and when). Downloads fetch the full log however long it gets. Anyone signed in
with the lab account can use this. The lab head can also export the `bookings` and
`issues` tables from the Supabase **Table Editor**.

## Usage report

Press **Usage report**, pick a date range, and press **Run**. For each instrument you get
total hours, internal and external hours, sessions, and the number of people and of
external people. Below that is the external share of booked time and a list of external
organizations with their hours. **Download CSV** saves both tables. It is the utilisation
evidence an equipment grant asks for, including the access-by-external-users figure for
NSERC RTI, and it builds up from the day you start.

---

## If something looks wrong

**"Not connected yet"**: the two values in `config.js` are missing or have a typo.

**"That account or password is not right"**: check the lab account's email and password.
If the account was just created, check that **Auto Confirm User** was ticked.

**"Could not reach the database"**: the URL or key in `config.js` is wrong, or
`schema.sql` has not been run.

**An instrument is missing**: check that `active` is ticked in the instruments table.

**The page has not changed after an edit**: GitHub Pages takes a minute or two to update.
Reload the page.

## What this deliberately does not do

Everyone in the lab shares one account, so the system cannot tell members apart. The name
typed at the top is on the honour system: anyone signed in can book under any name and
cancel a booking by typing that person's name. Someone who leaves the lab keeps access
until the password is changed. If that ever stops being enough, Supabase supports
individual accounts and Microsoft sign-in, and the page can be upgraded without losing
any data.
