# Setup — Tally → MongoDB → Dashboards (testing copy)

Three moving parts:

1. **Extractor** (`pipeline/`, PowerShell) — runs on/near the Tally server, pulls data, pushes to Mongo.
2. **API** (`server/`, Node) — reads Mongo, serves `/api/dataset` + the dashboards.
3. **Dashboards** (`consolidated/`, `projected/`) — fetch from the API in "MongoDB (auto)" mode.

> **Security:** the Atlas URI/password is a secret. Set it as an environment
> variable only — never commit it. If you pasted it into a chat, rotate it in
> Atlas (Database Access → edit the DB user → new password) and update the env var.
> Also add your machine(s) to Atlas **Network Access** (the local Tally box and
> wherever the API runs). For a quick test you can allow `0.0.0.0/0`, then tighten.

---

## A. One-time: stand up the API

Anywhere that can reach Atlas (your PC for testing, or Render for a shared URL):

```bash
cd server
cp .env.example .env
#  edit .env:
#    MONGODB_URI=mongodb+srv://USER:PASS@YOUR-CLUSTER.mongodb.net/Tally_Live?retryWrites=true&w=majority
#    INGEST_TOKEN=some-long-random-string      (only needed for the hosted-API push path)
npm install
npm start          # -> http://localhost:3000   (dashboards at /consolidated/ and /projected/)
```

Sanity check: open http://localhost:3000/api/meta — should return `{}` counts until you load data.

For a shared deploy, use `render.yaml` (set `MONGODB_URI` + `INGEST_TOKEN` as Render secrets).

## B. One-time: historical backfill (1 Apr → today)

On the Tally server (Tally running, company loaded, gateway on 9001). Pick ONE push path:

**Path 1 — direct to Atlas (needs Node + `MONGODB_URI` on this machine):**
```powershell
setx MONGODB_URI "mongodb+srv://USER:PASS@YOUR-CLUSTER.mongodb.net/Tally_Live?retryWrites=true&w=majority"
# (reopen the shell so setx takes effect)
powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -FromDate 20250401 -ToDate 20260716 -Branch kol -Company "CDC PRINTERS 2025-26"
node ..\server\loader.js --dir "$env:USERPROFILE\Desktop\tally_export" --branch kol
```

**Path 2 — through the hosted API (PowerShell only, no Node needed):**
```powershell
powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -FromDate 20250401 -ToDate 20260716 `
  -Branch kol -Company "CDC PRINTERS 2025-26" `
  -IngestUrl "https://YOUR-API-URL" -IngestToken "some-long-random-string"
```

A full year is ~250 day requests (~a few minutes; run off-hours — 11 users share that server).

**On `413 Payload Too Large`:** a whole year is tens of thousands of vouchers and
one JSON body of that size is refused outright — nothing is stored. Both push paths
now send in chunks of 2000 vouchers, so this shouldn't happen; if it still does,
lower the batch: `-ChunkSize 500` on the `.ps1`, or `--chunk 500` on `loader.js`.
The files stay on disk either way, and every push is an idempotent upsert on
`branch:guid` — so just re-running is safe and costs nothing but time:

```powershell
node ..\server\loader.js --dir "$env:USERPROFILE\Desktop\tally_export" --branch kol `
  --url "https://YOUR-API-URL" --token "your-token" --chunk 1000
```

## B2. Multi-year backfill (older financial years, e.g. 2015-16 onwards)

CDC keeps **one Tally company per financial year**, so history is pulled year by
year. `run_backfill.ps1` walks that loop; it is resumable, and it will not disturb
the live sync.

**Step 0 — ask Tally which years it actually holds** (only *open* companies answer):

```powershell
powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -ListCompanies
```

**Step 1 — dry run**, to check the FY → company-name mapping before pulling anything:

```powershell
powershell -ExecutionPolicy Bypass -File .\run_backfill.ps1 -Branch kol -FromFY 2015 -ToFY 2024 -Plan
```

Names default to `CDC PRINTERS {FY}` (→ `CDC PRINTERS 2015-16`). Override the odd
year out with `-Companies "2019-20=CDC PRINTERS PVT LTD 2019-20"`.

**Step 2 — run it.** One Tally request per day of history, so a decade is **hours,
not minutes**. Run it off-hours, and expect to do it in sittings — finished years
are recorded in `tally_export\backfill_state.json` and skipped on the next run.

```powershell
$env:CDC_INGEST_URL   = "https://YOUR-API-URL"
$env:CDC_INGEST_TOKEN = "some-long-random-string"
powershell -ExecutionPolicy Bypass -File .\run_backfill.ps1 -Branch kol -FromFY 2015 -ToFY 2024
```

Tally only answers for the companies **currently open** in it. If a year's company
isn't loaded, that year aborts on the `-MinLedgers` safety floor and is *not* marked
done — open it (Alt+F3 → Select Company) and re-run. Run once per branch, on the box
that holds that branch's companies.

### What makes a backfill safe

- **The live ledger master is never overwritten.** A `-Historical` pull sends
  `masterMode: 'merge'`, so the old company's ledgers land in separate
  `histLedgers`/`histGroups` fields. Reads union them with the live master, **live
  winning** — so old-only parties still classify as debtor/creditor, while parties
  opened since 2015 keep their current group. An ordinary sync the next morning
  leaves the backfilled names alone.
- **The incremental sync is untouched.** `-Historical` refuses to combine with
  `-Incremental` (an old company's ALTERID counter would poison the branch's
  high-water mark) and never writes `sync_state`.
- **Nothing is deleted.** Backfill vouchers upsert on their Tally GUID, which is
  per company — so old years can't collide with current ones, and re-running a year
  is a no-op. The incremental sync's deletion reconcile is scoped to the dates it
  actually scanned, so it will never delete backfilled history.
- **Offline Tally box?** Drop `-IngestUrl`; each year is written to
  `tally_export\<branch>_<from>_to_<to>_*.json`. Push each year with
  `node ..\server\loader.js --dir <dir> --branch kol --historical` — the
  `--historical` flag is what keeps the merge semantics (rename the pair to
  `<branch>_Master.json` / `<branch>_Transactions.json` per year first).

### Re-syncing the current year for bill-wise allocations

Bill-wise receipt matching needs the `bills` field, which only vouchers pulled with
the current extractor carry. Vouchers synced before it fall back to date FIFO — no
wrong numbers, just no bill-level settlement. To upgrade the current year, do a
plain full pull (**not** `-Historical`: the current company *is* the live master):

```powershell
powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -FromDate 20250401 -ToDate 20260331 `
  -Branch kol -Company "CDC PRINTERS 2025-26" `
  -IngestUrl "https://YOUR-API-URL" -IngestToken "some-long-random-string"
```

It upserts on GUID, so existing vouchers are updated in place — the `bills` field is
added and nothing is duplicated.

### On a shared / RDP machine: make sure you are talking to YOUR Tally

Tally's HTTP port is per-machine, not per-user: whichever instance starts first
binds `9001`, and on a terminal-server box with many people logged in that can be
**someone else's Tally, in another RDP session**. The extractor then pulls whatever
companies *that* instance has open — which looks exactly like "my company is not
loaded", even though it is open on your own screen.

Check who owns the port:

```
netstat -ano | findstr :9001
tasklist /FI "PID eq <the PID it printed>" /V
```

Compare the `Session#` with your own Tally's (`tasklist /FI "IMAGENAME eq tally.exe" /V`
— yours is the row with your username and a window title). If they differ, give your
Tally its own port: **F1 → Settings → Connectivity → Client/Server configuration**,
`Tally acting as: Server` (or Both), `Port: 9019` (any free port — confirm with
`netstat -ano | findstr :9019` that nothing answers). Then pass it to every script:

```powershell
-TallyUrl "http://127.0.0.1:9019"
```

`run_daily.ps1` and `run_backfill.ps1` take `-TallyUrl` too — a scheduled task left on
the default `9001` will quietly sync another instance's company into your branch.

### Fixing a branch that got the wrong company

If a pull ran with `-Branch kol` but `-Company "…(Ahmedabad)…"` (or the reverse),
that company's vouchers are now sitting in the wrong branch, and the branch's ledger
master was replaced by the wrong company's too. **Re-running the correct pull does not
fix it**: the two companies' vouchers have different Tally GUIDs, so the keys never
collide, nothing is overwritten, and the branch ends up holding *both* companies —
every total is the sum of two companies.

The wrong rows have to be deleted. `-Reset` does that first, then pushes, and only
after the Tally pull has succeeded (so a Tally that answers badly can never leave the
branch empty):

```powershell
# 1. Kolkata: wipe kol over this range, then push the real Kolkata data
powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -Reset `
  -FromDate 20250401 -ToDate 20260820 -Branch kol -Company "CDC PRINTERS 2025-26" `
  -IngestUrl "https://YOUR-API-URL" -IngestToken "some-long-random-string" -ChunkSize 1000

# 2. Ahmedabad: same, with the Ahmedabad company
powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -Reset `
  -FromDate 20250401 -ToDate 20260820 -Branch ahm -Company "CDC PRINTERS PVT LTD. (Ahmedabad) - 2025-26" `
  -IngestUrl "https://YOUR-API-URL" -IngestToken "some-long-random-string" -ChunkSize 1000
```

Then confirm at `https://YOUR-API-URL/api/meta` — each branch should show a voucher
count and date range that match what Tally reports for that company alone.

## Checking coverage for one period

`/api/meta` counts the whole collection by default, which mixes the back-filled
years in with the current one. Add a range to ask about a single period:

| URL | Answers |
|---|---|
| `/api/meta` | totals and date range per branch, all years |
| `/api/meta?from=20250401` | plus a `window` block: count and first/last date from Apr 2025 on |
| `/api/meta?from=20250401&byMonth=1` | plus `months: { "202504": 1234, ... }` |
| `/api/meta?from=20250501&to=20250531&byDay=1` | plus `days: { "20250509": 41, ... }` |

`to` is optional and inclusive; both dates are `YYYYMMDD`.

Read the breakdown for **absences**. A month missing from `months`, or a working
day missing from `days`, holds nothing at all — that is a gap to re-pull, not a
quiet month. A month whose count is a fraction of its neighbours is the same
signal in softer form.

- `-Reset` clears **only `-FromDate`..`-ToDate`** for that branch, so back-filled
  older years survive. `-ResetAll` clears every date instead — use it when you don't
  know how far the bad data spread.
- It also drops that branch's master (the next push rebuilds it) and its incremental
  sync high-water mark (an ALTERID from the wrong company means nothing; the next
  incremental sync re-scans). If you have back-filled older years, re-run those
  back-fills afterwards so their `histLedgers` come back.
- Pushing from another machine instead: `node server/loader.js --dir <folder>
  --branch kol --url https://YOUR-API-URL --token <your-token> --reset` (or
  `--reset-all`).
- The endpoint behind it is `POST /admin/reset {branch, from, to}` (or `{branch,
  all:true}`), token-protected like `/ingest`.

### Viewing backfilled years

Fetch **one financial year at a time** (portal date boxes: `01-04-2015` →
`31-03-2016`). Two reasons:

- The dashboard derives "current FY" from the **latest voucher date in the loaded
  range**, and its FY toggle only reaches that year and the one before it. Load
  2015-16 alone and 2015-16 becomes the year on screen.
- `/api/dataset` returns every voucher in the range in one response. A decade at
  once is a very large payload for the browser to parse.

## C. Daily schedule

`run_daily.ps1` auto-detects the push path (API if `CDC_INGEST_URL` is set, else
direct loader if Node + `MONGODB_URI`, else writes files only). Set the env vars
once, then point Task Scheduler at `run_daily.bat`:

- **Direct-to-Atlas:** set machine env `MONGODB_URI`.
- **Via hosted API:** set machine env `CDC_INGEST_URL` (and `CDC_INGEST_TOKEN`).

Task Scheduler → Create Basic Task → Daily (e.g. 2:00 AM) → Action: *Start a program*
→ `...\pipeline\run_daily.bat`. Optional arg `-TrailingDays 7` re-pulls the last
week so edits to recent vouchers are caught. Logs land in `pipeline\logs\`.

### The weekly sweep (automatic)

With `-Incremental`, every 7th day the run is followed by a **full re-read of the whole
scan window** (`-SyncFromDate`..today). Nothing to schedule: it rides on the daily task.

Why it exists: the incremental sync asks Tally *what changed since the last run*. An edit
it was never told about — one that slipped past on a dropped connection, or happened
before the branch was first synced — has an ALTERID below the mark and is **invisible to
it for ever**. That cost a ₹23,423 sale and a ₹2,428 journal on one ledger, found only
because somebody exported that ledger by hand. The sweep consults no ALTERID, so an edit
has nothing to hide behind.

- **Every branch's daily sync runs first; the sweeps run after all of them.** The sweep
  reads the window a day at a time and takes **hours, not minutes** — run inside the
  branch loop it left Ahmedabad waiting on Kolkata's sweep with no sync at all.
- It only **adds and overwrites**. Deletions are the incremental's own reconcile, which
  runs first, every day.
- Counted in **days elapsed**, not "is it Sunday" — this machine is not always on, and a
  sweep missed because the box was off would wait another week.
- The date is recorded **only when the pull reached Mongo**. A sweep that failed and
  ticked itself off anyway is worse than none: it would wait a week with the hole intact.
- `-SweepDays 14` changes the interval, `-SweepDays 0` turns it off, `-Sweep` runs one now.
- The stamp lives in `pipeline\logs\sweep_<branch>.txt`. Delete it to force a sweep.

It is a long pull — seventeen months of vouchers for Kolkata — so expect the weekly run
to take considerably longer than the other six.

### Re-pulling one window, however far back

```powershell
powershell -ExecutionPolicy Bypass -File .\run_daily.ps1 -From 20260101 -To 20260331
```

The daily incremental sync only revisits what Tally reports as **changed since the last
run**. An edit that slipped past once is therefore never looked at again — and that is
what leaves one stale voucher sitting in an otherwise perfect ledger. `-From`/`-To`
re-reads those days in full and overwrites each stored voucher with what Tally holds now.
It runs through this script on purpose, so the token stays in the environment instead of
being typed into a command line.

It only **adds and overwrites**. A voucher Tally has since deleted is removed by the daily
sync's own reconcile, not by this. Nothing outside the window is touched either way.

`/diag/ledger.html` is how you find out a window needs it: export the disputed ledger out
of Tally, and the page names the vouchers that differ.

## D. View it

Open the dashboard (`/consolidated/` or `/projected/`), keep the default
**MongoDB (auto)** tab, leave API base blank if the page is served by the API
(else paste the API URL), and click **Fetch**. Default range = 1 Apr current FY → today.

---

## Which port serves which company

`run_daily.ps1` does not assume. Left alone it probes **both usual ports** - 9019 and
9001 - asks each which companies it has open, and pulls every company from whichever
port is actually serving it. On a shared or terminal-server box the two branches often
sit behind different ports, and 9001 can belong to another user's Tally entirely.

```
[09:57:00] http://127.0.0.1:9019: serves 'CDC PRINTERS PVT LTD. (Ahmedabad) - 2025-26'
[09:57:01] http://127.0.0.1:9001: serves 'CDC PRINTERS 2025-26'
[09:57:01] --- branch kol (CDC PRINTERS 2025-26) ---
[09:57:01]   pulling from http://127.0.0.1:9001
```

**A company open on both ports is pulled once**, from whichever answered first - it is
the same company either way. A company open on neither is **skipped** with a line
saying so, rather than pulled from the wrong place and stopped by the MinLedgers guard.

`-TallyUrl` on the command line is a deliberate act: it pins one port and no probing
happens. **`CDC_TALLY_URL` only goes to the front of the list** - a value set once on one
machine must not quietly cancel the search that finds the other branch. Change the list
with `-TallyUrls "http://127.0.0.1:9019,http://127.0.0.1:9002"`.

Any `localhost` address is rewritten to `127.0.0.1`, and the rewrite is logged. An old
scheduled task or environment variable should not be able to reintroduce the IPv6 hang.

The lookup itself lives in `TallyToJson.ps1 -ListCompaniesJson`, which prints the same
companies `-ListCompanies` shows, as JSON and nothing else. One implementation, so the
two can never disagree about what is open.

## "Unable to connect to the remote server" - and Tally hangs

`netstat -ano | findstr :9019` tells you which of two very different things is wrong.

Nothing listed: nothing is listening on that port. Check Tally's own setting -
TallyPrime **F1 (Help) > Settings > Connectivity > Client/Server configuration** -
that it acts as **Server** and on which port.

Listed, but with a line like this:

```
TCP  [::1]:9019   [::1]:58963  CLOSE_WAIT   27552   <- Tally
TCP  [::1]:58963  [::1]:9019   FIN_WAIT_2    6680   <- PowerShell
```

Two things are visible there. The connection went over `[::1]`, the **IPv6** loopback:
on Windows `localhost` resolves to IPv6 first. And Tally is in `CLOSE_WAIT` - it never
closed its end - which wedges the listener, so every later request reads as "Unable to
connect to the remote server" however open the company is.

Use **`http://127.0.0.1:PORT`**, never `localhost`. That is why the scripts default to
the IPv4 loopback. A wedged Tally has to be restarted once to free the stuck socket;
after that, IPv4 requests do not leave one behind.

Re-running the pull against a wedged Tally makes it worse - each run knocks five more
times. Stop, restart Tally, sit it at **Gateway of Tally**, then check with the
lightest request there is:

```powershell
powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -ListCompanies -TallyUrl "http://127.0.0.1:9019"
```

## Incremental sync (ALTERID) — catches backdated entries, edits & deletions

Tally stamps every voucher with an `ALTERID` that increments on **any** create or
edit, regardless of the voucher's date. The incremental mode uses this to sync
only what actually changed since last run — including **backdated** entries/edits
anywhere in the FY — and reconciles **deletions**.

How a run works:
1. `GET /api/sync-state?branch=X` → the last `ALTERID` we processed.
2. One lightweight metadata scan of the whole FY (`guid + date + alterId` per voucher).
3. Dates containing any voucher with `alterId >` last → **re-pulled in full** and replaced.
4. Any voucher whose `guid` is no longer in Tally → **deleted** from Mongo.
5. High-water `ALTERID` saved back.

Requires the API (`-IngestUrl`). Run it daily instead of the full pull:

```powershell
# both branches, incremental
powershell -ExecutionPolicy Bypass -File .\run_daily.ps1 -Incremental
```
Or one branch directly (dry-run first to see the plan without writing):
```powershell
powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -Incremental -DryRun `
  -FromDate 20260401 -Branch ahm -Company "CDC PRINTERS PVT LTD. (Ahmedabad) - 2025-26" `
  -IngestUrl "https://YOUR-API" -IngestToken "SECRET"
```
The `/sync` response reports `replacedDates`, `deletedByDate`, `deletedMissing`
(reconciled deletions) and the new `lastAlterId`.

> First incremental run (no state yet) treats everything as changed = a full sync;
> subsequent runs are tiny. The metadata scan is one request even on a full FY.
> **Note:** the Tally metadata-collection request is new — validate one live run
> with `-DryRun` before trusting the nightly job (the `ALTERID`/`GUID` fetch field
> names can vary by TallyPrime build).

## Frequent incremental schedule (every 30 min)

For near-live data, run the **incremental** sync on a short interval instead of
once a day. Use `run_sync.bat` (a thin wrapper for `run_daily.ps1 -Incremental`,
both branches).

**Prerequisites** — if any is missing the job runs but nothing lands in Mongo:
- Tally **open** with the company loaded, gateway on `9001`.
- `CDC_INGEST_URL` (+ optional `CDC_INGEST_TOKEN`) set as a **machine/user env var**
  so the scheduled task inherits it. Incremental needs the hosted API's `/sync`
  endpoint — `MONGODB_URI` alone is **not** enough for incremental. (If the run log
  says *"Incremental requires -IngestUrl … falling back to full pull"* and
  *"mode=files … NOT pushed"*, this env var is missing — that is the #1 cause of a
  stale sync.)
- A user is **logged on** (Tally needs the interactive session).

**One branch per machine.** Each Tally box only has its own company loaded, so
sync only that branch from it — set `CDC_BRANCHES` (or pass `-Branches`):

```powershell
setx CDC_BRANCHES kol      # on the Kolkata box   (setx ahm on the Ahmedabad box)
```

Pulling the other branch from the wrong box returns ~empty ("Ledgers : 1 … 0
vouchers") and just wastes a request. `run_daily.ps1` defaults to both branches
for backwards compatibility, so on a single-branch box you **must** scope it.

**Register the task** (run once in an *Administrator* PowerShell; fix the path):

```powershell
schtasks /Create /TN "CDC_Tally_Sync_30min" /SC MINUTE /MO 30 /F `
  /TR "\"C:\path\to\CDC-Dashboard-Tools\pipeline\run_sync.bat\" -Branches kol"
```
(use `-Branches ahm` on the Ahmedabad box; omit it only if one Tally has BOTH
companies loaded.)

Or via the GUI: Task Scheduler → Create Task → **Triggers** → New → *On a schedule*,
**Repeat task every 30 minutes** for a duration of **Indefinitely** → **Actions** →
Start a program → `...\pipeline\run_sync.bat` → **General** → *Run only when user is
logged on*.

**Verify it's actually running:**
- After a run, the `sync_state` collection's `updatedAt` for **both** `kol` and
  `ahm` should jump to "now" and stay within a few minutes of each other — every
  successful incremental run bumps it, even when nothing changed. A stale or
  one-sided `updatedAt` means the task isn't firing (or is failing).
- `GET /api/sync-state?branch=ahm` returns the current `lastAlterId` + `updatedAt`.
- Each run writes a timestamped log to `pipeline\logs\` — open the latest to see
  the per-branch `sync posted: {...}` line (`replacedDates`, `upserted`, ...).
- Task Scheduler → the task → **History** tab shows the fire times and exit codes.

**Test it by hand first** (proves Tally + env vars + API all work):

```powershell
powershell -ExecutionPolicy Bypass -File .\run_daily.ps1 -Incremental
```

Watch the console for `sync posted:` per branch, then re-check `sync_state.updatedAt`.
If the manual run updates Mongo but the scheduled task doesn't, it's a Task
Scheduler config issue (wrong path, env vars not visible to the task, or "run only
when logged on" not set while the box is locked/logged off).

## Surviving a restart (so nobody has to start anything by hand)

The sync above needs two things a reboot takes away: **Tally running with the company
loaded**, and **a logged-on session** for it to run in. Miss either and `run_sync.bat`
still fires every 30 minutes and logs *"no company answered"* — the dashboard then
shows last week's figures with nothing on screen looking broken. Three pieces close
that, and only the third needs a human decision.

**1. Register the tasks** (once, in an *Administrator* PowerShell on the Tally box, **from inside the `pipeline` folder** — `cd` there first, or `.\Install-CdcAutostart.ps1` is not found):

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-CdcAutostart.ps1 -Branches kol
```

(`-Branches ahm` on the Ahmedabad box.) It replaces the hand-made task above with two:

| Task | Fires | Does |
|---|---|---|
| `CDC_Tally_Watchdog` | at logon, then every 10 min | `StartTally.ps1` — if no company answers the gateway, **starts Tally itself** |
| `CDC_Tally_Sync_30min` | at logon + 4 min, then every 30 min | `run_sync.bat -Branches …` |
| `CDC_Server_Watchdog` | at logon, then every 10 min | `StartServer.ps1` — if `http://127.0.0.1:3000/health` does not answer, runs `npm start` in `server\` (minimised window, output in `logs\server.log`). Skip with `-NoServer`. |

Both are **at logon** triggers, not bare schedules: after a restart the gap is minutes
rather than "whenever the next hour came round". Both are `IgnoreNew`, so the weekly
sweep's several hours cannot collect a dozen overlapping runs on top of it. Undo with
`-Remove`.

**2. Tally must load the company by itself.** `StartTally.ps1` can launch Tally; it
cannot click. Launched into the company-select screen, the gateway answers with an
empty list and the sync is no better off — so set the company to load on startup inside
Tally, once. Test it honestly: restart the box, log in, **touch nothing**, and ten
minutes later read `logs\watchdog.log`. It has to say *"company/companies open"*.

```powershell
powershell -ExecutionPolicy Bypass -File .\StartTally.ps1 -NoLaunch   # report only, changes nothing
Get-Content .\logs\watchdog.log -Tail 20 -Wait                        # watch it live
```

Its exit code says which thing is wrong — `0` answering, `2` no `tally.exe` found (set
`CDC_TALLY_EXE`), `3` answering but the expected company is not open, `4` launched and
never answered (company not auto-loading, or a licence screen), `5` Tally running with a
dead gateway (wedged socket, gateway off, or no company loaded). A **wedged** listener is
the one case it will not fix on its own: killing a Tally that may have an unsaved voucher
on screen is not something an unattended task should do, so it is opt-in with
`-RestartWedged`.

**3. Windows must log in by itself.** Tally is a desktop application with no service
mode, so a task set to *run whether the user is logged on or not* gets no desktop and
finds no Tally at all — which is why both tasks are *Interactive*. Until Windows logs
in on its own, a restart still needs a person:

- `netplwiz` → untick **Users must enter a user name and password** → OK → type the
  password twice. It stores that password on the machine, so do it only on a box that
  is already physically and network protected.
- **On an RDP box: disconnect, do not sign out.** Closing the window with ✕ leaves the
  session — and Tally — running. *Sign out* ends the session, Tally dies with it, and
  the watchdog then has nowhere to run.

## Balances for a trial balance

A trial balance as on any date is each ledger's **opening for that financial year** plus
every voucher from the first day of the year to the date. The vouchers are already in the
database; the openings, per year, are what this step collects. Each year also brings its
**closing** balances, and that is what proves the capture: opening + every voucher held
must equal Tally's own closing, ledger by ledger. The result is at `/diag/tb.html`
(Trial balance in the portal's top bar).

Every command below is copy-pasteable; the only thing to replace is `REAL_TOKEN`.

**1. The live company** (covers every financial year since its books began). Open it in
Tally, leave Tally idle at *Gateway of Tally*, and run once:

```powershell
powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -BalancesOnly `
  -FromDate 20250401 -Branch kol -Company "CDC PRINTERS 2025-26" `
  -TallyUrl "http://127.0.0.1:9019" `
  -IngestUrl "https://cdc-finance-automated.onrender.com" -IngestToken "REAL_TOKEN"
```

and the same for Ahmedabad:

```powershell
powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -BalancesOnly `
  -FromDate 20250401 -Branch ahm -Company "CDC PRINTERS PVT LTD. (Ahmedabad) - 2025-26" `
  -TallyUrl "http://127.0.0.1:9019" `
  -IngestUrl "https://cdc-finance-automated.onrender.com" -IngestToken "REAL_TOKEN"
```

After this the daily sync keeps the current year's balances fresh by itself; nothing more
to schedule.

**2. Each old year** (Kolkata, 2015-16 onward). The vouchers are already back-filled, so
this pulls balances only: minutes for all ten years, not hours. Open the old companies in
Tally (several can be open at once), then:

```powershell
powershell -ExecutionPolicy Bypass -File .\run_backfill.ps1 -Branch kol -FromFY 2015 -ToFY 2024 -BalancesOnly `
  -TallyUrl "http://127.0.0.1:9019" `
  -IngestUrl "https://cdc-finance-automated.onrender.com" -IngestToken "REAL_TOKEN"
```

A year whose company is not open is skipped and named; open it and re-run, finished years
are not repeated. Where a year's company has a different name, add
`-Companies "2019-20=Exact Company Name"` exactly as for the voucher back-fill.

**3. Read the verdict.** Open `/diag/tb.html`. Each year that was pulled is a chip at the
top; click one. The first section says either **CHECKED AGAINST TALLY** - every ledger's
opening plus vouchers equals Tally's closing, that year is completely captured - or
**DOES NOT MATCH TALLY**, with the ledgers that differ and by how much.

What a mismatch means, in the order worth checking:

| What you see | What it is |
|---|---|
| A handful of ledgers out, on a year back-filled long ago | Vouchers edited or added in Tally after the back-fill. Re-pull that year (`run_backfill.ps1 -Force`, without `-BalancesOnly`). |
| A warning sign on the year's chip | The Day Book did not answer for some days when the year was pulled; the days are listed on the page. Re-pull just those days. |
| Nearly every ledger out | The balances and the vouchers are from different companies (`-Branch`/`-Company` mismatch), or the wrong year's company answered. Check the company name shown under the heading. |
| Only the current year, by small amounts | Vouchers entered today after the last sync. The next sync closes it. |
| "Difference in opening balances" | Tally's own openings for that year do not balance among themselves. Tally shows the same figure on its own trial balance; it is in the books, not in the capture. |

`TallyToJson.ps1` exits `5` when the Day Book would not answer for one or more days (what
was read is still stored; the days are listed and sent to the server), and `6` when a
`-BalancesOnly` run got no balances at all (the company is not open, or Tally is not idle).

## After the yearly company split

CDC splits its Tally company once a year: `... 2025-26` is cut at 31 March and new
entries go into `... 2026-27`. The daily sync finds the new company by itself -- nothing
in the scripts names a year -- but four things are done once, by hand, on the Tally box.

**1. Pull the new files.** `git pull` in the repo folder, and check Render has deployed.

**2. Open the right companies.** In each Tally the sync reads, the NEW year's company
must be open. Confirm the exact names:

```powershell
powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -ListCompanies -TallyUrl "http://127.0.0.1:9001"
powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -ListCompanies -TallyUrl "http://127.0.0.1:9019"
```

The sync takes, per branch, the open company whose name ends in the latest year. Kolkata
is any name starting `CDC` without `Ahmedabad` in it; Ahmedabad is any name with
`Ahmedabad` in it. If a name does not fit, pin it: set `CDC_COMPANY_KOL` or
`CDC_COMPANY_AHM` to the exact name.

**3. Store the closed year's final balances** (minutes; the closed year's company must be
open for this step, and can be closed again afterwards):

```powershell
powershell -ExecutionPolicy Bypass -File .\run_backfill.ps1 -Branch kol -FromFY 2025 -ToFY 2025 -BalancesOnly -Force -TallyUrl "http://127.0.0.1:9001"
powershell -ExecutionPolicy Bypass -File .\run_backfill.ps1 -Branch ahm -FromFY 2025 -ToFY 2025 -BalancesOnly -Force -TallyUrl "http://127.0.0.1:9019" -CompanyPattern "CDC PRINTERS PVT LTD. (Ahmedabad) - {FY}"
```

(Change `2025` to the year just closed.) Do NOT pull the closed year's vouchers again:
they are already stored, and a split can renumber them, so a second pull would add a
second copy.

**4. Run the sync once by hand and let it finish:**

```powershell
powershell -ExecutionPolicy Bypass -File .\run_daily.ps1 -Incremental
```

The log must say `live company is '... 2026-27'`, then `COMPANY CHANGED`, then list every
day since 1 April. This one run re-reads the whole new year and takes hours; every day
is replaced, so nothing is counted twice. After it, the scheduled task carries on as
before with no change.

If the log says `This branch is already synced from ... a LATER year`, last year's
company is open and this year's is not: open the new one.

## Notes for this testing copy

- **Branches:** `run_daily.ps1` loads both:
  - `kol` -> company `CDC PRINTERS 2025-26`
  - `ahm` -> company `CDC PRINTERS PVT LTD. (Ahmedabad) - 2025-26`
- **Company name must match Tally exactly** (including any year suffix) or the
  gateway returns empty with no error (see `Tally_Extraction_Documentation.md` §5.3).
- **Idempotent:** re-running any date is safe — vouchers upsert on GUID.
