
# CDC Dashboard Tools — CHANGELOG

## v2.94 (server) — December 2026 — Loans: the Ind AS adjustment account is no longer listed as a term loan

Kolkata's term loans carried a row *Ind AS - Term Loan From Bank* at -₹5,81,628.61, marked
"in debit". It is an accounting adjustment against the loans, not money owed to a bank, and
it pulled the term-loan total about ₹5.8 L below what Tally shows for the loans themselves.
It is now left out, and counted in the note of ledgers excluded on purpose. Kolkata term
loans read ₹5.15 Cr and Ahmedabad ₹15.65 Cr, as in Tally.

## v2.93 (pipeline, server) — December 2026 — The daily sync follows the yearly company split by itself

The Tally company was split: `... 2025-26` now ends on 31 March 2026 and new entries go
into `... 2026-27`. The daily sync had the 2025-26 names written into it and would have
gone on reading the closed year.

- **The sync now picks the company itself.** For each branch it takes, of the companies
  open in Tally, the one whose name ends in the latest year. Nothing has to be edited
  after next year's split. (`CDC_COMPANY_KOL` / `CDC_COMPANY_AHM` can pin an exact name.)
- **It scans from 1 April of that company's year** (1 April 2026 now), not a fixed date.
- **The first run after a split re-reads the whole new year once.** Tally numbers changes
  separately in each company, so the old position is meaningless in the new one. The
  sync notices the company changed, says so in the log, and starts again. Every day is
  replaced, not added to, so nothing is counted twice. That one run takes hours.
- **It will not go backwards.** If only last year's company is open it stops with a
  message instead of re-reading a closed year.

2025-26 stays in the database exactly as it is.

## v2.92 (pipeline) — November 2026 — The extractor read the wrong company's "books begin" date when several were open

With several companies open in one Tally, the extractor took the date the books begin from
the **first company in Tally's list**, not from the company it was pulling. It showed up
when the old years were opened together: the 2023-24 pull announced its openings "as at
20190401", which is 2019-20's date.

- **The balances pulled for the trial balance were not affected.** Each year's balances are
  asked for with that year's own dates, written out in full.
- **What it could have affected** is the single opening balance the loan, funds-flow and
  party-balance pages use for the live company, if a daily sync ran while an older year was
  open in the same Tally. That opening would be stored under the older year's date and a
  year of postings added on top. The next sync after this fix stores it correctly again.

Old years should not be left open in the Tally the daily sync reads; open them for a
back-fill and close them afterwards.

## v2.91 (pipeline) — November 2026 — run_backfill.ps1 stopped before it started

`run_backfill.ps1` failed at once with *Cannot convert value "System.Object[]" to type
"System.Management.Automation.SwitchParameter"*. PowerShell ignores letter case in variable
names, so the script's list of years, `$plan`, was the same variable as its `-Plan` switch,
and a list cannot be stored in a switch. The list has been renamed. Nothing was pulled or
sent by the failed runs, so there is nothing to undo: pull the file again and re-run.

## v2.90 (pipeline, server, diag, portal) — November 2026 — Trial balance as on any date, checked against Tally

**The question was whether the capture is complete, and now the system can answer it
itself.** A new page, **Trial balance**, gives every ledger's balance for one company as on
any date — and above it a verdict: each ledger's opening plus every voucher held for that
year, compared with the closing balance Tally itself reports, ledger by ledger. Where they
all agree the year is completely captured, shown rather than believed. Where they do not,
the ledgers are named with the amount each is out by.

**What was missing, and is now collected:**

- **Each year's opening and closing balances.** Only the live company ever had them; an old
  year's pull was not allowed to store its own. They are now kept per company per financial
  year, so an old year no longer overwrites anything and every year can be answered for.
- **The chart of accounts as it stood each year**, so a ledger sits under the group it was
  in then, not the one it is in today.
- **The voucher-type master.** Orders, delivery notes and memoranda carry amounts and post
  nothing; which type is which is now read from Tally (the type each was created from)
  instead of guessed from its name.
- **Days Tally would not answer for.** A failed day used to look exactly like a day with no
  entries. It is now retried, reported, recorded against its year, and fails the run.

**What you need to run, once** (details in `pipeline/SETUP.md`, *Balances for a trial
balance*): a balances-only pull for the live company of each branch, and
`run_backfill.ps1 -BalancesOnly` for the old Kolkata years. It pulls no vouchers, so it is
minutes for all ten years. After that the daily sync keeps the current year fresh.

Not offered: a consolidated trial balance (the branches are separate Tally companies, so
there is nothing to check a combined one against), and any statement for a year whose
balances have not been pulled.

## v2.89 (server, diag) — November 2026 — A window that reaches back further than the data now says so

Asking either page for a window that starts before the oldest voucher held produced figures
that were quietly short, with every row still adding up — nothing on screen said the data
did not reach that far. Both now say it:

- **Funds flow** carries Tally's own balance back to the start of the window posting by
  posting, so it needs vouchers over that whole stretch. Where it does not have them, the
  page leads with it instead of footnoting it.
- **Capex** computes the change in advances purely from the postings inside the window — no
  opening balance enters that figure at all — so a window reaching back past the data
  understates it. The page now says so.

**The gap is counted in days, and only a real one is reported.** 1 April is a holiday and
the books open a few days into the year, so a window opening on the 1st against a first
voucher on the 10th is missing nothing; warning about that would teach the reader to skip
the warning that matters. Past a month it is reported with the number of days, because how
wide the gap is decides whether it can explain anything.

This matters most across the two companies: Kolkata is back-filled to 2015-16 and Ahmedabad
is not, so a consolidated window can be complete for one and a year short for the other.

## v2.88 (server, diag, portal) — November 2026 — Funds flow: where the money went, and how much of it was borrowed

A new page, **Funds flow**, beside Loans and Capex in the portal's own top bar and on the
landing page before any upload.

It opens with the three balances Tally itself keeps, at each end of the period: **what
customers owe us**, **what we owe suppliers** (and the net of the two — the money tied up in
trade), and **what we owe banks**. Then the change in each over the period, set against what
was spent on machines:

- money tied up in trade went up or down by this much,
- machines and buildings capitalised came to this,
- advances for machines not yet here moved by this,
- and borrowing rose or fell by this.

The headline is the question behind it: *of everything absorbed this period, this much came
from new borrowing* — with the share as a percentage.

**The two columns balance**, because a funds-flow statement that does not is read as an error.
The line that closes them is called **met from within the business** and is labelled on the
page as a balancing figure rather than a measurement — it is what the tracked uses cost beyond
the tracked borrowing, and this page has no way to break it down.

**Stock is not in it, by design.** The inventory in Tally is not maintained closely enough to
put a figure on, and a working-capital statement carrying a number nobody trusts is worse than
one that says it has none. Cash at bank, taxes and the rest of the balance sheet are out too,
and the page says so on its face.

The loan and capex halves are **the loan page's and the capex page's own figures**, asked for
from the same code rather than worked out again, so the three pages cannot drift apart. Where
the window ends on the day Tally's stored closing stands, the page checks its receivables and
payables against Tally's own and says whether they reconcile.

## v2.87 (voucher) — November 2026 — The printed voucher says why

**The narration is on the printed voucher now.** It was on the journal layout and missing
from the invoice layout — which is nearly every voucher anyone prints — so a sales or
purchase voucher came out as a page of figures with nothing on it explaining what the job
was. One block now serves both layouts, placed where Tally puts it (under the tax summary,
above the declaration), and a narration typed over several lines stays over several lines.

**And no more blank second page.** A short voucher measures exactly one A4, and floating
point decided whether it fitted — it usually did not, so every journal downloaded as two
pages with a hair-line of nothing on the second. A voucher that overflows by a band rather
than a page (a narration that pushed the signature box over the edge) is now shrunk by up to
8% to stay on one sheet; beyond that it paginates honestly, as a two-item tax invoice with a
full HSN summary still does.

**A guard that was passing on nothing.** The voucher test's stand-in for MongoDB did not
understand `$ne`, which `/api/dataset` uses to leave out cancelled vouchers, so that query
returned an empty list — and the three checks after it (the dashboard payload strips voucher
details, keeps ledger amounts, keeps the `guid` the drill-down links on) were green without
ever seeing a voucher. Fixed, and all three now actually run.

## v2.86 (diag) — November 2026 — Capex opens on the whole year, with a 5 lakh floor

The capex page used to open on *1 April to today*; it now opens on **the whole current
financial year**, 1 April to 31 March. "What have we spent this year" is a question about
the year, and an end date in the future costs nothing — there are no vouchers after today.

**Ignore items under** starts at **₹5,00,000**, so a year of chairs, printers and plug
points no longer buries the machines. It takes *5L*, *50k* or plain rupees, a box it cannot
read turns red and is treated as no floor (erring towards showing more, never fewer), and
setting it to **0** shows every entry. The note at the top says all of this, and says what
the floor does and does not touch: *assets bought* and *capex this period* are of what
passed it, while assets sold, the advances and depreciation are Tally's own figures and are
left alone.

The loan page still opens on the year **to date** — a borrowing statement's closing balance
has to stand on a day that has happened.

## v2.85 (diag) — November 2026 — No more rows of "0" and a dash in what was bought

**What was bought** and **by asset group** listed thirty-nine ledgers at `0` items and no
amount. Those are ledgers that were only *credited* in the window — sold, scrapped, or
written down against the asset itself — and both columns of those tables are about buying,
so they had nothing to put in either. They are skipped now, which also makes each table add
up to exactly the Total printed under it.

Nothing stopped being counted: what left the books is still in the **assets sold or
scrapped** figure at the top and in the *Sold off* column of **every entry**, where a
disposal belongs.

## v2.84 (diag) — November 2026 — Three sections off the capex page; the two guards move into the workbook

**HOW THE ENTRY WAS BOOKED is gone, and so is the funding label on every row.** It read the
purchase voucher's other legs and reported which ledger the entry was made against. That is
not how the machine was paid for, whatever the column was called, and three attempts at
wording it ("on supplier credit", "financed by a loan", "booked to supplier account") were
each read as a claim about money. `funded` is still on the API; nothing on the page reads it.

**ADVANCE ACCOUNTS NOT COUNTED and NOT COUNTED: NAMED LIKE AN ASSET GROUP are no longer
sections.** Both were guards, and one of them earned its place — it is how *Advance for
Machinery* was found missing from the advances figure. But 146 staff advances and the advance
income tax drowned the single row that mattered, and the group list said the same thing about
*Sundry Creditor - Fixed Assets* every time. They are now **two sheets in the Excel
download** — *Advances not counted* and *Groups not counted* — and rule 5 on the page says
where to find them. Nothing has stopped being checked; it has stopped taking up the screen.

## v2.83 (portal, diag) — November 2026 — Two advance figures that are not the same figure, and a way back

**The 1.01 Cr and the 7.70 Cr were both right and read as though one of them was wrong.**
The 7.70 Cr is the *balance*: everything still lying with machine suppliers for machines
that have not come, whenever it was paid, taken straight from Tally's own closing balances.
The 1.01 Cr is the *movement*: how much that balance rose between the two dates at the top
of the page. Only the movement belongs in a figure for one period — adding the whole balance
would count every advance again in every window after it. The two lines now say *balance* and
*rise this period* in the labels themselves, a paragraph states plainly that they are
different measures and must never be added, and the balance-sheet card reads **advances out
in total**.

**"Moved between asset accounts" is gone from the page.** The question it answered — why a
capitalisation journal is neither a purchase nor a sale — is bookkeeping, not a business
figure, and the section made readers stop and work out what it meant. The arithmetic behind
it stays exactly as it was: `min(assetDr, assetCr)` is still held out of both additions and
disposals, which is what stopped the Ahmedabad factory appearing twice (once as the
work-in-progress leaving, once as the building arriving), and rule 3 on the page still says
so.

**Dates are pickers, not typed YYYYMMDD boxes**, on both the capex and the loan pages. The
capex page had also lost its default dates in an earlier edit and opened with both boxes
empty, so the first *Load* answered "from and to are required"; it starts on this financial
year to date again. The loan page's period heading now reads *01-Apr-2026* rather than
*20260401*.

**There is a way back out of Loans and Capex.** Opened from the landing page they used to be
plain links *out* of the portal, and the portal's own top bar only exists once data is
loaded — so there was nothing to click to get back to P&L, Cashflow or Projection. They now
open inside the portal, with a bar carrying **Back to portal** and the other page. Opened on
their own (a bookmark, or a link from outside) both pages show the same bar at the top, and
hide it when they are inside the portal so it cannot double up.

## v2.82 (server, diag) — November 2026 — The payment list is gone: what Tally capitalised, and what Tally says is still out

Two ₹3.7 Cr Manugraph payments for the Web Offset machines were missing from the
payment-by-payment list while the ₹10 L ones were in it. That list only ever worked by
deciding which creditors sell machines, and that judgement had already been wrong in both
directions — a freight forwarder counted in full, a machine maker left out entirely, a
stitching-wire supplier counted for over a crore. **A list that is confidently incomplete is
worse than no list**, so it has been removed.

What is left asks nothing of anybody's judgement:

- **What Tally capitalised** — every fixed-asset addition, with the voucher, the supplier
  and the narration behind each one.
- **What Tally says is still out** — the closing balance of the capital-advance accounts,
  on its own date.
- **Depreciation**, beside them, because that is how the balance sheet reads.

**Capex for the period** is now simply *assets capitalised + the rise in capital advances* —
two accounts, following the change in them rather than the payments, which is still what
stops an advance and the machine it buys being counted twice. Over a machine's life the
periods add to exactly what it cost: pay ₹3 Cr of advance (₹3 Cr), the ₹5 Cr machine arrives
(only the ₹2 Cr not already advanced is new), paying the supplier later adds nothing.

It is **capex committed, not cash**. A machine booked but not yet paid for is in it; a
cheque written against an old bill is not. The page says so.

Gone with the list: the creditor-name matching, the consumable refusal list, the
learned-from-purchases supplier rule, the bill-reference matching, the FIFO
advance-settlement labelling, the one-year lookback query and every diagnostic that existed
only to guard them. The page is shorter, and every figure on it now traces to an account
rather than to a rule.

## v2.81 (server, diag) — November 2026 — As the balance sheet shows it

Tally's balance sheet already answers two of these questions cleanly, so the page now reads
its figures instead of rebuilding them. A new section at the top of the money half:

- **Assets added this period** — what reached the fixed-asset ledgers.
- **Advances out — machines not come**, dated, taken straight from the closing balance of
  the capital-advance accounts under Current Assets. Tally's own figure.
- **Depreciation this period** — an expense, never capex, shown because the three belong
  together.

The advance figure matters most. It was being inferred from the payments inside the window,
which can only ever see the window — an advance paid three years ago for a machine still not
delivered appeared in Tally and in no reconstruction here. The closing balance carries
everything still out, and it is dated, because a balance means nothing without the day it
stands on. If any advance account has no closing stored, the page says how many rather than
letting a half-pulled master read as a small figure.

Depreciation is matched by ledger name, with the accumulated-depreciation contra under Fixed
Assets excluded so the charge is counted once and never as a disposal of the machine.

## v2.80 (server, diag) — November 2026 — The other company is not a supplier, and a wire supplier is not a machine supplier

Two faults found by reading the page's own two lists against each other.

**A machine moved between Kolkata and Ahmedabad was counted as bought.** The group owned it
the day before. A platen die cutter Ahmedabad bought from Smitkal in February was sent to
Kolkata in September and counted again there; four more went the other way through the
inter-branch account — about ₹1 Cr of machines appearing twice in a consolidated total, once
when really bought and again when they crossed between the companies. A row whose voucher
has an inter-branch counterparty (`Branch / Divisions`, the same test the year-on-year panel
has always used) is now kept out of additions, disposals and every rollup, and listed in its
own section with the voucher.

**A supplier counted as capital that has never sold us an asset is now named.** Stitching
wire bought every month from a supplier filed in a machinery creditors group came to over a
crore of "capex" without a single fixed asset to show for it — the pattern is unmistakable
once the payment list and the purchase list are put side by side, and nothing on the page
was putting them side by side.

The page now does: every account treated as a machine supplier that received money in the
period but appears nowhere as the seller of an asset is listed with the total paid to it.
It is **still counted** — the group Tally files an account in is a better authority than
anything guessed here — but the doubt is on the page instead of in the total.

## v2.79 (server, diag) — November 2026 — "Unexpected token '<'": the capex query was scanning the whole decade

The capex page started failing with `Unexpected token '<', "<!DOCTYPE "... is not valid
JSON`. That is a request coming back as a **web page** rather than data — Render's gateway
answering because the query took too long.

Two changes landing together caused it. The page now always asks for **both companies** so
the branch selector can filter without reloading; and the supplier pass had just started
reading **three years** before the window. The vouchers index is `{branch, date}`, so a
query that names no branch cannot use it — `date` is its second key — and a date-only
filter scans the entire decade. Four years of that, with every ledger map, was past what
the gateway would wait for.

Fixed three ways, each worth having on its own:

- **A plain `{date: 1}` index.** Every consolidated query on this database was quietly
  scanning, not just this one.
- **The lookback is one year, has a deadline, and is allowed to fail.** It only improves
  the narrowest of the rules — a supplier inferred from a purchase — and the headline
  figure does not use it at all. If it cannot be read in time the page still loads and
  says what was skipped, instead of returning nothing.
- **The pages explain their own failures.** `r.json()` on an error page throws a message
  about a `<` character that names neither the request nor the cause. Both diag pages now
  read the response as text first and report the status, what actually came back, and the
  usual cause — asleep, restarting after a deploy, or a query that ran long.

## v2.78 (server, diag) — November 2026 — An advance stops being one when the machine turns up

Payments for presses long since installed still read **"advance — machine not here yet"**.
The label was written the day the money left and never revisited, so a 2024 proforma payment
for a machine running on the floor today was still being reported as money out against
something undelivered.

Each advance payment is now told whether its own money is still sitting in the advance
account. Every posting to those accounts is run **FIFO in date order** — a credit releases
the oldest money in the account, which is how an advance account actually behaves: the first
proforma paid is the first machine to arrive. A payment whose money has been released reads
**"advance — machine has since arrived"**; one still out keeps the old label. Part-released
counts as still out, because the machine is not here until all of it is.

The two total separately on the cards, so *what is still out against machines that have not
come* is a figure you can read off the page rather than work out by hand. Both filter and
sort like any other kind.

The period figure is unaffected — it was never counting payments, only the movement in the
balances, so an advance that converts into a machine already cancelled itself there.

## v2.77 (server, diag) — November 2026 — What a payment is, and how we knew, are two different columns

*"Paid a machinery supplier"* and *"paid a supplier who sold us an asset"* sat side by side
in the cash list as though they were two kinds of payment. They are the **same** kind —
settling a machine supplier's bill — recognised two different ways, and nothing on the page
said which bucket was which or why it mattered.

They are now two columns. **What kind** is the stage of the purchase the money is at: paid
straight for an asset, an advance before the machine arrives, or settling a machine
supplier's bill. **Counted because** is how that account was recognised as capex at all:
the group Tally files it in, its own name saying machinery, or its having actually sold us
an asset. Both filter and sort.

So `Pinghu Bindex Machinery Co.,Ltd.` reads *paid a machine supplier's bill* · *by name* —
same kind of payment as Robotjet, different evidence behind it. And the one restriction
that matters is now visibly tied to the evidence rather than to a label: an account that
**exists** for machinery counts in full; an account inferred from a single purchase counts
only against that purchase's bill, which is what keeps a freight forwarder's ordinary
invoices out.

## v2.76 (server, diag) — November 2026 — Capex for the period, computed without guessing at anything

Every rule that tried to decide **which supplier sells machines** has been wrong in both
directions — a freight forwarder counted in full, a machine maker left out altogether. So
the page now leads with a figure that never asks:

```
    Assets capitalised
  + Advances paid, machine not here yet      (rise in capital advances)
  - Still owed to machine suppliers          (rise in capital creditors)
  = Capex this period
```

Three balances Tally itself keeps — fixed assets, capital advances, machinery creditors —
and no opinion about any supplier. It follows the **change** in those balances rather than
the payments, which is what stops an advance and the machine it buys being counted twice.

Pay a ₹3 Cr advance: advances rise, nothing is capitalised, capex is ₹3 Cr. The ₹5 Cr
machine arrives with ₹2 Cr still owed: ₹5 Cr capitalised, advances *fall* ₹3 Cr, owed rises
₹2 Cr — capex is **nothing**, which is right, because the ₹3 Cr left last year and the ₹2 Cr
has not left yet. Pay the balance: owed falls, capex is ₹2 Cr. Over the three periods
3 + 0 + 2 = the ₹5 Cr machine, each rupee landing in the period it actually left. The test
drives exactly that machine through three separate windows.

The payment-by-payment list stays, below it, answering the narrower question of **which
cheques** — that one does rely on knowing who the machinery suppliers are, so the two need
not agree to the rupee, and the page says so. A machine bought on a term loan is in the new
figure even though no money left the bank: the bank paid the supplier and you owe the bank.

## v2.75 (server, diag) — November 2026 — A machine maker's own name counts, and the purchase is looked for further back

**`Pinghu Bindex Machinery Co.,Ltd.` was nowhere on the page.** It is a binding-machine
maker filed under ordinary Sundry Creditors, still being paid in instalments — so no group
said machinery, and no purchase voucher existed yet to learn from. Matching creditors on
their group alone was too strict in the direction opposite to the Emirates problem.

A creditor is now matched on **its own name** as well, with the consumables and services
that ride in on the same words refused by hand — spares, oil, lubricants, repairs, service,
hire, freight, clearing, insurance. *Machinery Spare Parts Co* and *Machine Oil & Lubricants
Ltd* stay out; what goes into a machine is not a machine.

This is the one rule on the page that guesses from English, so it says so. Every matched
account now shows **how** it was recognised — by the group it is filed in, by its own name,
or by having actually sold us an asset — and a name match is listed as that one company
rather than counted into a total for "Sundry Creditors". What the refusal list threw out is
listed too, under *Names that say machinery but were refused*: a wrong word there would
otherwise take a real machine supplier off the page in silence.

**And the purchase is now looked for three years behind the window.** The supplier pass only
ever read the dates on screen, so a machine bought in March and paid in April taught it
nothing — yet the purchase is the thing that identifies the supplier and names the bill. A
second narrow query covers a machine being paid in instalments without scanning the decade.

## v2.74 (server, diag) — November 2026 — A freight forwarder is not a machinery supplier

Ten payments to **Emirates Logistics India Private Limited** — ₹1.76 Cr of ordinary import
freight — were sitting in capex cash as *"paid a supplier who sold us an asset"*.

They were there because the rule was too generous. Emirates' clearing charges on one import
had been capitalised into a machine's cost, which is correct accounting; the evidence rule
then concluded that Emirates was a machinery supplier, and counted **every** payment to them
as capital. A party is not a category: one capitalised invoice does not make every invoice
from that company capital.

**A bill reference is exact where a party is not.** The asset purchase raises a bill against
the supplier; a payment that settles *that* bill is capex cash, and a payment settling any
other bill of theirs is not. Both sides are already in the vouchers, so the refs raised on
asset vouchers are recorded and an evidence-recognised supplier now contributes only what a
payment allocates against one of them. A payment naming no such bill contributes nothing.

This narrowing applies only to suppliers recognised **by evidence**. An account kept for
machinery suppliers or capital advances still counts in full — that group exists for
machinery, so every rupee through it is capital.

What is now excluded is stated rather than quietly dropped: the cash section reports the
total paid to such parties against their other bills, and says why it is not in the figure.

**And the page now states its own rules.** A new *How this page decides* section sets out all
five — what counts as an asset, bought versus sold, moved rather than bought, what counts as
capex cash, and what is never cash. The rules had accumulated to the point where they were
not guessable from the figures, which is a thing the page should say rather than a thing to
be asked.

## v2.73 (diag) — November 2026 — Amount ranges, and branch stops being a reload

**Min/max boxes on every amount column** — *bought for*, *cash out*, *moved*, and on the
loan page *closing* and *net change* — plus a date range on the capex lists. They take what
a person actually types: `1.5cr`, `25L`, `50k` or plain rupees. Nobody counts the zeroes in
15000000 to ask for "over 1.5 crore", and a miscounted one silently filters out the thing
they were looking for; a box it cannot read turns red rather than filtering on nothing.

An amount range ignores rows with no amount: *bought for under 20 L* means an amount under
20 L, not the absence of one. Without that, asking for small purchases returned every
disposal row as well, nought being under everything.

**Branch on the capex page is now a filter rather than a query.** Both companies come down
in one fetch and the selector narrows what is shown, so Consolidated → Kolkata → Ahmedabad
is instant with no reload; only the dates and the floor still need *Load*. Every figure on
that page is a sum over the rows, so narrowing the rows gives the same answer the server
would — and that is checked, not assumed: on Consolidated the page recomputes its own
totals and compares them against the server's, showing a red **CHECK FAILED** panel if they
ever differ. The Excel export follows what is on screen.

The loan page keeps its reload: its openings, facility split and sweep net come out of the
movement engine and are not row sums, so they cannot be re-derived in the browser honestly.
Its account table's own branch dropdown needs no reload.

## v2.72 (server, diag) — November 2026 — "Advance for Machinery" was not matching, and the capex cash was nearly all of it

Cash out on capex read **₹83.62 L against ₹13.01 Cr of assets bought**. It looked merely
small; it was broken.

**The rule required the words `plant & machinery`.** Ahmedabad's advances sit in a group
called **`Advance for Machinery`** — one ledger per supplier, named after the supplier
(`Heidelberger Druckmaschinen Aktiengesellschaft`, `Gaiapac Middle East FZ-LLC`), so neither
the group nor the ledger matched the phrase. Every rupee paid against a proforma was missing,
which on these books is most of the capex cash: a machine is paid for long before any
creditor is touched. The rule now recognises machinery, machine, equipment and plant — and
`machinary`, which is how the Ahmedabad masters spell it. It still never matches a bare
`capital`, because `Capital Account` is the root of every group chain in Tally and would make
the whole company capex.

**And because vocabulary always runs out, the suppliers are now learned from the data.**
Every payable credited on a voucher that debits a fixed asset is, by the evidence of that
purchase, a supplier of fixed assets — so payments to it are capex cash whatever its group is
called. A machinery supplier filed under ordinary Sundry Creditors is now counted, and the
page says which accounts were recognised by their group and which by having actually sold us
something.

**Every advance account is listed with whether it counted.** The ones that did not are shown
under *Advance accounts NOT counted as capex*, so money left out of the figure is visible
rather than silently missing — which is exactly how `Advance for Machinery` went unnoticed.

The misleading *Of that, paid from bank* card is gone. It read ₹0 because a machine is booked
against a supplier or an advance and the purchase voucher touches no bank account, so it sat
beside a real cash figure looking like a fault. The header now says plainly that none of the
purchase figures is cash, and points at the cash section.

## v2.71 (diag) — November 2026 — Every long table filters and sorts

Nobody reads 600 capex entries or 133 loan accounts top to bottom. Four tables — capex's
*Every entry*, *Cash out*, *Moved between asset accounts*, and the loan page's *Account by
account* — now take a search box, dropdowns built from the data itself (asset group, how it
was booked, branch, bought/sold; kind of payment; kind of borrowing, in-debit, sweeping,
moved-in-this-window), sortable headings with a direction arrow, a "showing N of M" count
and a one-click **clear**.

**A filtered total is recomputed from the rows on screen**, and says so — *Total of these 5
row(s)*. A total still showing the unfiltered figure beside a filtered list is read as the
answer to the question just asked, which is how a page starts lying quietly. On the loan
page the unfiltered total is still Tally's own, covering the nil accounts hidden from the
list; the moment a filter is on it is recomputed and relabelled.

Two things that had to work and now do: typing in the search box keeps the cursor (only the
table body and the count are rebuilt per keystroke, not the toolbar), and expanding a loan
account still works after sorting or filtering — the toggle is delegated on the container and
bound once, rather than re-bound on every render.

## v2.70 (server, diag) — November 2026 — Capex from the cash side, advances included

**"What is my cash out because of capex" was a question the page could not answer.** It
reported what was capitalised, and an asset is capitalised the day it is ready — the money
left on its own vouchers, often months earlier, and never through the asset ledger at all.
So the payments are now followed directly: every voucher that credits a bank, cash or OD
account, counting the part of it that went to an asset, to a supplier of machinery, or as an
**advance against a machine that has not arrived yet**. The debits are read rather than the
bank total, so a payment run settling one machine and three paper bills contributes only the
machine. It has its own section, a card in the header, a month chart, and a sheet in the
workbook.

Selling an asset is not negative capex spend: proceeds from scrapping old laptops came back
as cash out of −₹3,00,000, quietly netting a disposal into the money gone out. An asset leg
counts only when it is debited. A refund from a machinery supplier does count, because that
is capex cash coming back.

The accounts the cash is followed through are recognised from the group Tally files them in
— Kolkata's is literally `Sundry Creditor - Fixed Assets` — and the rule is deliberately
narrow. A general `Advance to Suppliers` account holding both paper and machinery cannot be
split by any rule here, so it is left out rather than guessed at. What *was* matched is
listed on the page, because a machinery account missing from that list is money silently
absent from the figure.

**And "how it was funded" was describing the wrong thing.** *On supplier credit* is not a
statement about funding — it was simply the account the purchase was entered against, which
is how every machine is booked in Tally whether or not it had already been paid for against
a proforma. The section is renamed **How the entry was booked — not when it was paid**, its
labels say what they mean, and it points at the cash section for the money.

## v2.69 (server, diag) — November 2026 — Capitalising the Ahmedabad factory was not a 44 Cr disposal

**Nothing was sold.** When the Ahmedabad factory was finished, journals 274, 415 and 418–421
credited every work-in-progress ledger the building and its machines had been accumulated in
and debited the finished assets. `/api/capex` read each leg on its own: a credit to a fixed
asset is a disposal, so it reported ₹44.30 Cr of machines nobody sold — and the matching
debits counted the same ₹44.30 Cr a second time as assets bought. The factory appeared
twice over, once as the WIP leaving and once as the building arriving.

A voucher's asset legs are now weighed against each other first. Whatever is debited to one
asset and credited out of another on the same voucher is a **transfer**: only the excess on
either side is a real purchase or a real disposal. A capitalisation journal nets to exactly
nothing, which is the correct answer — the company owns what it owned the day before, under
a different name. The transfers are not hidden: they have their own section, *Moved between
asset accounts — not bought, not sold*, with the two sides totalled so they can be seen to
match, and a card in the header.

**And "paid from bank ₹0" now explains itself.** A machine is booked against its supplier on
a *Purchase - Fixed Assets* voucher and paid weeks later on a separate one, so the purchase
touches no bank account and the payment is a settlement of a bill rather than a second
purchase. Nil there is the normal case, not a missing figure, and the page says so.

## v2.68 (server, diag) — November 2026 — One printer was four capex rows, and two warnings that could not be acted on

**A creditor group named "Sundry Creditor - Fixed Assets" was being read as a fixed-asset
group.** Kolkata files the suppliers of its machines there. `/api/capex` tested the joined
group chain for the words "fixed assets", so every one of those suppliers became an asset —
and one ₹21.33 L printer produced four rows: the genuine asset leg; the creditor leg, which
is a credit and therefore read as a **disposal** of the same amount; the bank payment that
settled it a month later, read as a second purchase and labelled *financed by a loan*
because the OD was its other leg; and the exchange difference on it. Additions, disposals
and the funding split were all inflated, and the supplier's name appeared in the **Item**
column. Classification now walks the chain top-down: a payables, receivables or bank group
reached before any fixed-asset group disqualifies everything beneath it. Groups dropped this
way are listed on the page under *Not counted: named like an asset group, filed as a
liability*, so a real asset group filed somewhere unusual stays visible.

**Thirty interest ledgers were being offered as loans that might be filed wrongly.**
"Interest on Term Loan with HDFC Bank", "Overdraft Interest - ICICI Bank", "Insurance -
Export Credit" — all named like a borrowing, all deliberately excluded, and all listed under
*"if one of those is a real loan, move it under a loan group in Tally"*, which would be
wrong advice thirty times out of thirty. Interest owed is not money borrowed. They are now
reported as a single count, and the near-miss list is left for the ledgers that are a real
question.

**And the coverage-gap warning was contradicting the cross-check standing beside it.** The
page said a one-day gap between the openings' date and the oldest voucher could be hiding
anything — directly under a verdict that all 133 accounts reconcile to Tally's own closing
balance. If the books reconstruct end to end, nothing happened in that gap that moves a
figure. The note now says that, and still names the back-fill for anyone who wants the gap
closed on paper.

## v2.67 (portal, server, diag) — November 2026 — Loans and Capex move onto the main page, and the narration comes back

**The narration column was blank on every capex row, and always had been.** The extractor
stores a voucher's narration inside `details` (`details.narration`), but `/api/capex`
asked MongoDB for a top-level `narration` field — which no voucher has — so every row came
back `undefined` and the column rendered empty. `/api/yoy/vouchers` carried the identical
mistake, which is why the year-on-year drill-down's `party || narration` fallback had never
once shown a narration. Both now read it from where it is actually kept, and the capex rows
carry the voucher reference as a second-best when Tally itself typed no narration. A test
holds it: the fixture writes narration where the real extractor writes it, so code reading
a field no voucher has fails by name.

**"Spend" and "Disposal" are accounting words.** The capex page now says **Assets bought**,
**Of that, paid from bank**, **Assets sold or scrapped** and **Net increase in assets** on
the cards, and **Bought for** / **Sold off** / **Note from Tally** on the table — with a line
above the table saying a row carries a figure in one column or the other, never both. The
page also says how many entries carry no narration in Tally, rather than leaving the reader
to wonder whether the column is broken. Every voucher number in the list is now a link
straight to that entry at `/voucher/`.

**Loan movement and Capex are on the portal's own top bar.** They used to be reachable only
by typing a `/diag/` URL. The two existing buttons lost their parenthetical contents lists —
now plain **📘 Consolidated** and **📈 Projected**, with the full list in the tooltip — and
**🏦 Loans** and **🏭 Capex** sit beside them, shown in place. Both pages answer from the
database and need no upload, so the landing page links them too, before anything is loaded.
They are embedded rather than re-implemented: a second copy of the loan arithmetic inside
`portal/index.html` is exactly the drift the engine-lifting exists to prevent.

## v2.66 (server, diag) — November 2026 — Capex gets its own page

`/diag/capex.html` (`GET /api/capex`): every posting that DEBITS a fixed-asset or
capital-work-in-progress ledger, dated, with the item, the voucher, the supplier and the
narration, plus rollups by month, asset, group and funding. Assets are classified per
branch from that branch's own master, as loans are. Depreciation and repairs are expenses,
not capex, and an accumulated-depreciation ledger filed UNDER the asset group is excluded
by name — writing an asset down is not buying one.

**An addition is not cash out.** It is recorded the day the asset is capitalised; the money
may have left earlier, later, or over five years. Each row says how it was funded (cash /
credit / loan / other), read off that voucher's OTHER legs, with a loan leg winning over a
creditor leg because a machine on term finance usually touches both. Disposals are reported
apart and never netted into spend. `npm run test:capex`.

The loan page became a dashboard in the same pass: stacked closing-balance columns by kind
per period, one small-multiple panel per kind on a shared scale, and a kind × period matrix.
Two chart defects showed up only on screen and nowhere in any validator — a 520px chart
stretched to 1300px, and a gridline labelled "1.3 Cr" sitting at 1.25 Cr. Charts are now
capped at their natural width and gridlines pick a nice STEP (1/2/5 x 10^k) and let the top
follow.

## v2.65 (server, diag) — November 2026 — Export credit is its own kind, not a flavour of secured debt

Tally files PCFC and PCRE under Secured Loans because they are secured. But a packing credit
drawn per shipment and repaid when the export proceeds land is not a seven-year loan on a
press, and one total answers neither question. The group now picks the family
(`od_cc` / `unsecured` / secured / other) and `EXPORT_KW` (pcfc, pcre, packing credit, bill
discount, pre/post-shipment, export credit/finance) then splits secured and other into
**export** and **term**, read from the sub-group AND the ledger name. `Buyer's credit` is
NOT export credit — it finances imports. An `od_cc` account keeps its kind whatever facility
it funds, since a sweeping account is reported by its balance.

## v2.64 (server, diag) — November 2026 — An OD's churn is not borrowing, and an opening has two halves

Three changes from reading the first real run of the loan page over the live books.

**An OD or CC account sweeps, so its gross flow is meaningless.** One Citi OD showed
₹204 Cr drawn against ₹169 Cr repaid in seven months — every receipt pays an OD down and
every payment draws it up, so that is the company's turnover passing through, not
borrowing decisions. It was ₹222.97 Cr of the ₹276.97 Cr "drawn" headline and it buried
the ₹54 Cr of genuinely new facilities. The headline now reads **facilities drawn /
facilities repaid / OD-CC net**, the per-account rows show net rather than gross for
sweeping accounts, and the gross is one checkbox away. The split reconciles to the same
closing as the gross does — `opening + drawnFacility − repaidFacility + sweepNet` — and a
test holds that for every period.

**Accrued interest was being counted as borrowing.** `Interest on Term Loan Payable` and
`Interest on PCRE Loan Payable` sit under `Current Liabilities > Liability for Expenses`,
and the name rule caught them because they say "Term Loan" and "PCRE Loan". They are
interest *owed*, not money borrowed. `liability for expenses` and `provisions` are now
never-borrowing groups, and the name path additionally refuses `interest`, `subvention`,
`receivable`, `provision`, `charges`, `commission` and `penalty`. Those exclusions block
only the *name* path, so a real facility the GROUP says is a loan is untouched — "L/C
Payable to Muller Martini" under Secured Loans still counts.

**The opening now comes back in two halves**, and this is the one that matters for
reconciling. `openingParts.tally` is the opening balance Tally itself carries on its own
day; `openingParts.postings` is everything we added between that day and the window
start. When an opening disagrees with Tally, **which half is wrong is the diagnosis** — a
wrong Tally half means the master (openings never pulled, or pulled for the wrong
company), a wrong postings half means vouchers we do not hold. One combined figure cannot
say which, and on a sweeping OD the postings half is a year of turnover, so a small gap
there moves the opening by crores. Shown in the header and per account on expansion.

Also: accounts that close **in debit** (more repaid than the account ever held) are
flagged by name in a warning box with their figures, since that is usually a gap in the
vouchers rather than a fact about the loan; and the ~120 dormant accounts — lenders long
repaid, car loans closed — are hidden behind a count by default instead of burying the
dozen that are live.

## v2.63 (server, diag) — November 2026 — Loan movement: `/diag/loans.html`

**A new page: what every borrowing did, period by period.** Opening, drawn, repaid and
closing for each loan account — secured and unsecured loans, OD and CC, packing credit,
PCFC, bill discounting, term loans — by **day, week or month**, for one branch or
consolidated. Each period's closing is the next one's opening, so the statement reads
straight down and can be put beside Tally at any date inside it. There is a per-kind
summary, a per-account table that expands into that account's own statement, a
voucher-level drill-down on every period with movement, and an Excel export with three
sheets.

**A loan outstanding is shown POSITIVE** (`drawn` adds, `repaid` subtracts). That is the
opposite of the Dr-positive scale the receivables code uses, deliberately: a report
reading *"loan outstanding: −1,62,00,000"* is a report that gets misread.

**Which ledgers count** is decided by the group Tally itself put them in — Secured Loans,
Unsecured Loans, Bank OD/OCC, Loans (Liability) — plus a ledger under Current Liabilities
whose *name* says packing credit, PCFC, cash credit, bill discounting, WCDL, term loan or
buyer's credit. Reading the name matters because the group chain never contains it, which
is exactly how PCFC accounts hid for a year. Money **we** lent out (Loans & Advances) is
never counted, and a ledger named like a loan but grouped elsewhere — "Term Loan Interest"
under Indirect Expenses — is listed as a **near miss** rather than silently dropped: a loan
missing from a loan report is the one error nobody would spot.

**Both ledger maps are read.** A packing credit sits under Bank OD A/c, which the
extractor files under `party_ledgers`, while a secured loan lands in `ledgers`. The
fixture puts one borrowing in each and insists both are found.

**The opening is Tally's own**, plus every posting between the day it stands on and the
window start — and *minus* any posting inside the window but before that day, which the
opening already contains, or it would be counted twice. A branch whose opening balances
were never pulled gets movement and is **told** it is movement, not a balance.

The arithmetic lives in `server/loanMovement.js` with no database in it, so it is tested
directly rather than through Mongo; `/api/loans` is a thin adapter. `npm run test:loans`
runs both halves — 29 assertions on the arithmetic (including that every closing carries
forward, that a drawdown and a repayment on the same day both survive, and that a window
starting before the openings stand still ends at the right figure) and 22 on the endpoint.
A day-by-day request spanning more than 800 periods is refused with the bucket to use
instead. Cancelled and optional vouchers reach no figure here either.

One bug the tests caught while being written: `'unsecured loans'` **contains**
`'secured loans'`, so a substring test in the wrong order labelled every director's loan as
secured debt. The group keywords are now ordered, and a test fails by name if they are
sorted.

## v2.62 (portal, server) — November 2026 — A renamed ledger is one party, and its money stops vanishing

**A ledger renamed in Tally was two parties — and the old one's money disappeared.**
Vouchers keep whatever was typed at the time, so after a rename the older ones carry the
old spelling. The projection matched names exactly, so `A.K.Trading Paper Pvt.Ltd.` and
`A K Trading Paper pvt ltd` were two accounts. The old one did not merely split off: a
name the master no longer holds classifies as **Unclassified**, which is neither a Sundry
Debtor nor a Sundry Creditor, so its purchases left payables **altogether** while the
payments typed under the new name settled nothing and sat as an advance. Meanwhile the
P&L tab, which normalises punctuation when it classifies, had been counting that same
ledger correctly the whole time — so the two tabs disagreed about whether the money
existed, and no amount of merging names by hand changed it.

`__cdcCanon` now resolves a name the master does not hold to the master ledger whose name
matches **once punctuation and case are ignored** — the same equivalence
`buildLookups`/`findParent` already use for classification, so nothing new is asserted
about identity. Renames of that shape merge by themselves, with nobody touching the merge
screen.

Two guards. Only a normalised form belonging to **exactly one** master ledger is used, so
two real ledgers differing only in punctuation stay two accounts — then only a human can
say otherwise, which is what the merge map is for. And the alias map still wins outright,
so a merge already saved is never overruled.

This touches the server too: the year-on-year fold runs the same canonicaliser
(`plEngine.js` lifts it), so the Sales Analysis tab, `/api/clients` and the year-on-year
figures merge these names as well — **after a rebuild**, since those are stored.

Four new assertions in `npm run test:proj`, including the money that used to vanish and
the two-real-ledgers safety case.

## v2.61 (portal) — November 2026 — A return is not an invoice

**A return booked on a `Sales ...` or `Purchase ...` voucher type was added as a fresh
invoice instead of reducing the balance.** One paper supplier read **6.29 Cr** payable
against Tally's **1.62 Cr** in Kolkata (and nothing in Ahmedabad). The sale and purchase
paths read the party's posting through `Math.abs()`, so a posting that went the *other*
way — a purchase return, a rate adjustment, a reversal booked on the same voucher type —
lost its direction and was filed as another bill. That is wrong by **twice** the returned
value: once for failing to subtract it, once for adding it.

So the sign rule introduced in v2.59 for journals now governs **every** voucher type, and
nothing takes `Math.abs()` of a posting any more:

| | Cr (+ve) | Dr (−ve) |
|---|---|---|
| Sundry Debtor | settles a bill | raises one |
| Sundry Creditor | raises a bill | settles one |

The voucher type decides exactly one thing: a sale or a purchase opens its bill as a
`New Ref`, so that is all that is read when one of those *raises* a bill. Everything else
may carry either kind of reference. Seven separate collection branches — sales, purchases,
receipts by exact name, payments by exact name, journals, credit notes, debit notes —
collapse into one, which is the point: there is no longer a per-type assumption about
direction that can be wrong. Credit and debit notes now also carry their **allocations**,
so a credit note reverses the bill it *names* rather than the oldest open one.

**Pred vs Actual held a third copy of the same inference** — Receipt types by exact name,
a journal recognised by its loan or branch leg, credit notes — so a PCFC knock-off was
collection that *neither* side of that tab could see, and an export customer showed a
permanent shortfall against a projection that now expects it. It uses the same sign rule,
less sale and purchase types, because a return is a reduction and not a collection.

Four new assertions in `npm run test:proj`, including the partial return that read
6,00,000 where Tally said 4,00,000.

## v2.60 (portal) — November 2026 — The uploaded bills file was being counted twice

**An uploaded bills CSV was added on top of the vouchers that already held those same
bills, doubling the party exactly 2×.** One paper supplier read **6.29 Cr** payable
against roughly half that in Tally. No amount of name-merging touches this: nothing is
misfiled, one bill is simply present twice.

The CSV is what Tally showed **open on the day it was printed**. The vouchers now carry
bill-wise allocations back to April 2015, so as soon as the loaded window reaches back
past a bill's own date, the voucher that *raised* that bill is already in the set and the
CSV's row is the same money again. It doubled whether or not the reference still matched,
because Tally re-types references and two spellings of one bill simply became two bills.

Two ordinary routes into it. Loading a window that starts before 1 April 2025 while a
payable CSV sat in the browser's cache doubled that party — and the bills slots **are**
cached between sessions, so a file uploaded months ago is still being applied. Worse,
uploading a **fresh** CSV, which is the obvious thing to do when a figure is being
checked, doubled every party on it: every bill on a current snapshot falls inside the
loaded window.

**A bill raised on a date the loaded window covers is now dropped from the openings** —
the vouchers are the source once they reach it, which is already the standing rule for
that file. Where the vouchers do *not* reach, the snapshot still stands and is still the
only source, so an opening from before the window plus this window's own invoices adds up
exactly as the design intends. What gets dropped is **counted and returned**
(`openingsDropped`, and a console line naming the figure): openings quietly ceasing to
count is not something anyone should have to infer from a number that moved.

Six new assertions in `npm run test:proj` hold both sides of it, including the re-typed
reference and the case where the CSV is the only source.

## v2.59 (portal) — November 2026 — An invoice paid through a loan is no longer outstanding for ever

**Receivables was overstating what export customers owe.** One customer read **17.45
lakh** on the portal against **6.74 lakh** in Tally, and it was not the only one. The
cause is the way an export bill is financed: the bank advances against the invoice
(PCFC / packing credit), the customer's money reaches the bank, the loan is knocked off,
and a **journal** squares the customer. No Receipt voucher is ever written — so an
engine that only believes receipts leaves that invoice open at full value for ever.

This was supposed to have been handled, and the attempt is instructive: it tried to
*recognise* a settlement from the voucher's **other** leg — counting a journal only when
a loan ledger was debited, or when the other branch appeared in it. A PCFC journal
defeats that four ways at once. The packing-credit account sits under **Bank OD A/c**, so
the extractor files it under `party_ledgers` while the test only read `ledgers`. The
loan keywords were matched against the **group chain**, which never includes the ledger's
own name, so "PCFC Loan 0012" under Bank OD matched none of them. The type was tested as
`'Journal'` exactly, while every other voucher type in that file is matched by prefix, so
"Journal - Export" fell straight through. And a realisation whose other leg is exchange
difference, or a bad debt written off, has no loan and no branch in it at all.

**So the inference is gone.** A posting to a Sundry Debtor moves that debtor's balance
and its **sign** says which way: Cr settles a bill, Dr raises one — on every voucher
type, carrying whatever bill references the posting holds, so the bill the journal
**names** is the bill that closes. Creditors, mirrored. Nothing asks what the other leg
was, because double entry already said it. This is also what `/api/bills/audit` has
always done on the server: it nets allocations with no voucher-type filter. The portal
was the only place that filtered, and it was the one that was wrong.

Three consequences worth knowing: a journal that **debits** a customer now correctly
*raises* what it owes (that direction was missed entirely before, understating some
parties); a **bad debt written off** stops being outstanding, as it does in Tally; and
renamed receipt or sales voucher types — "Receipt - Export", "GST Sales 26-27" — are now
handled by sign instead of falling through a fixed list. Memos, reversing journals and
the order/inventory vouchers post nothing and are excluded by name (`NOPOST`).

The **cashflow actuals** tab had the same blind spot in its PCFC block and is fixed the
same way: the loan leg is looked for in both ledger maps, the instrument is recognised by
ledger name as well as group (`packing credit`, `bill discount`, `pcfc`, `pcre`, `wcdl`
— deliberately *not* `bank od`, or every overdraft current account would report itself
as a loan repayment), and journals are matched by name rather than equality. The
branch-settlement block's skip test was widened identically, so a journal carrying both
a loan leg and a branch leg cannot be claimed by both and counted twice.

**New: `npm run test:proj`.** `server/projEngine.js` lifts the receivables engine out of
`portal/index.html` by regex and runs it in Node — the browser's own code, not a copy of
it — and `server/test_proj_fake.js` pins every shape above, starting with the reported
figures to the rupee. Renaming the engine fails that suite by name, deliberately.

## v2.58 (pipeline) — November 2026 — The Tally box picks itself up after a restart

**A reboot no longer stops the sync.** Until now the 30-minute sync quietly needed two
things that a restart takes away — Tally running with the company loaded, and a logged-on
session for the task to run in — and when either was missing the job still fired on time
and logged *"no company answered"*. Nothing looked broken; the dashboard simply stopped
moving. Two new scripts close that:

- **`pipeline/StartTally.ps1`** — asks the gateway whether a company is open (through
  `TallyToJson.ps1 -ListCompaniesJson`, the same lookup `run_daily.ps1` uses, so there is
  no second implementation to drift) and, if nothing answers, **starts Tally itself**,
  then polls until it comes up. It finds `tally.exe` by the usual install paths, by
  `CDC_TALLY_EXE`, or — best — by remembering the path of a Tally it once saw running, so
  an unusual install configures itself. Harmless to run every few minutes: when Tally is
  answering it writes one line and stops. Its exit code names the fault rather than
  burying it, and it will **not** kill a running-but-wedged Tally unless asked with
  `-RestartWedged`, because a Tally with an unsaved voucher on screen is not something an
  unattended task should close.
- **`pipeline/Install-CdcAutostart.ps1`** — registers both tasks properly in one go:
  the watchdog at logon and every 10 minutes, the sync at logon + 4 minutes and every 30.
  **At logon**, not a bare schedule, so the gap after a restart is minutes; and
  `IgnoreNew`, so the weekly sweep's several hours cannot gather a dozen overlapping runs
  behind it. `-Branches` is required, not defaulted — it is the guard that keeps one
  company's vouchers out of the other branch.

What is left is one setting apiece, and both are said out loud by the installer rather
than assumed: the company must be set to **load on startup inside Tally** (the watchdog
can launch Tally, it cannot click), and **Windows must log in by itself** (`netplwiz`) —
Tally has no service mode, so a task that runs with nobody logged on gets no desktop and
finds no Tally at all. On an RDP box, **disconnect, never sign out**: signing out ends the
session and takes Tally with it. `pipeline/SETUP.md` has the whole checklist and how to
prove it worked without trusting it.

## v2.57 (server, pipeline) — October 2026 — Drafts count nowhere, and per-customer product rows

**Cancelled and optional vouchers are now excluded from every figure.** The extractor
fetches Tally's `ISCANCELLED` and `ISOPTIONAL`; the fold drops them at `addVoucher`, so
every line, party, date and total behind the dashboards and the client endpoints drops
them without a reader remembering to, and the queries that read vouchers directly carry
a shared `LIVE_ONLY` filter.

A cancelled voucher carries no postings and was already harmless. An **optional** one is
the dangerous half: a draft Tally leaves out of all its own reports, which reaches the
Day Book looking exactly like a real sale. The flag is **stored rather than dropped** at
the extractor (a voucher cancelled after we stored it must be able to turn its copy off)
and is **unset again** when Tally stops reporting it, because an optional voucher
confirmed later is an ordinary sale and a flag that stuck would exclude it for ever.
Coverage counts and `/diag` deliberately still show them.

**`/api/products?by=party`** returns one row per customer × item, with `ledger` on every
row, and the list is paged (`offset`, `rows_total`, `returned`, `nextOffset`) with a
tie-broken sort so paging cannot repeat one row and drop another. The window is capped
at 400 days and a wider one is **refused with the limit named** — a truncated answer to
"what did we sell" is worse than an error, because nothing in it says which part is
missing.

**Why a voucher did not count is now reported**, separated: `skipped.notASale` (a
purchase with stock items is not a sale) against `skipped.saleWithoutDebtor` (revenue
nobody is on the hook for — an inter-branch sale dropped by consolidation, or a debtor
under a group the hierarchy does not reach). The second comes with up to 20 samples
naming voucher type, number and the revenue at stake, because those two numbers want
opposite responses and one combined `unattributed` count could not tell them apart.

## v2.56 (server) — October 2026 — Two endpoints the CRM needs, so it cannot invent its own numbers

A second application now reads this data to filter customers by what they bought. Two
of its four questions had no endpoint, and both would have been answered by a
re-implementation of rules that already live here.

**`GET /api/sales/monthly`** — one row per customer, one column per calendar month,
flat and sparse. The same fold `/api/yoy/party` serves, but that one answers with the
drill-down tree the panel draws, figures keyed by a slot index into a decade laid end
to end with April as month 0. Re-deriving which slot was which month is where an
integration invents an off-by-one, so the months are named here, once, as `YYYYMM` —
which joins straight onto a voucher's own `date`. A month with no invoice is **absent**
rather than zero, because that absence is the question behind *"bought last month but
not this month"*.

**`GET /api/products`** — what was sold, by stock item or HSN, over a date window and
optionally for one customer. The only endpoint that reads raw vouchers: line items live
in `details.items`, which `/api/dataset` projects away. It absorbs the three things a
caller would otherwise get wrong — **whose** invoice it was (the fold's own
`attribution()`, exported rather than copied, because on a cash sale the bank leg is
often bigger than the customer's and a naive unwind books the sale to the bank),
**which** product (Tally's description block is item + description lines + batch joined
by newlines, so the product is its first line), and the quantity's **unit** (summed per
unit, never added across them).

Both are pinned by tests that state the trap: the bank leg on the fixture voucher is
deliberately the larger one, and the months are asserted to start in April.

Still open, deliberately: the read endpoints remain unauthenticated.

## v2.55 (server, page) — October 2026 — The client list says whether its dates are built

The first/last sale dates are folded **per financial year**, and the 30-minute sync
refolds only the years it touches. So between adding the dates and the next *full*
rebuild, only the clients who bought something in a refolded year carried one — and the
page called the rest *"bought nothing since FY 2020-21"*, which is a different statement
about the business and the wrong one. One full rebuild fixes the data; this fixes the
reading of it.

`/api/clients` now returns **`traded`** (rows with sales in the window) and
**`datesComplete`**, and counts `filled.lastSale` against `traded` rather than against
every row — a client that has gone quiet has no first sale, and counting it as missing
would read as broken for ever. The page names the shortfall and says what to press.

Pinned by a test that proves what happens after the rebuild: a sync of one year moves
that client's last sale forward and leaves its first sale, which lives in a year the
sync never touched, exactly where it was.

## v2.54 (server, pipeline, new page) — September 2026 — Every client, as a spreadsheet

**`/diag/clients.html`** writes one row per customer: ledger name, parent group, GSTIN,
PAN, full address, state, country, contact person, mobile, phone, email, the **first and
last sale to the day**, a total, and one column per financial year — FY 2020-21 onwards
by default.

One row per **client**, not per ledger: a customer carrying three spellings is one row
under the name the merges point at, and the row says how many spellings are behind it.
Its contact details are read across all of them, because the ledger in use today is
often the empty one — the address was typed when the account was opened, under whatever
name was current then.

The figures and the dates come out of the same `yoy_party` fold the Sales Analysis tab
reads, never from a second scan. A client list that disagreed with the dashboard the
same salesperson is looking at would be worse than no list.

A client that has bought nothing since the window opened is still a row, with empty year
columns. That is usually the row being looked for.

Two new things had to be stored for it:

- **When each client first and last bought**, per financial year, in the same pass and
  by the same attribution as the amounts. Per year rather than as one pair, because a
  one-year rebuild splices years: a single pair could only ever be widened, so an
  invoice deleted in Tally would go on being that client's first sale for ever. Needs
  one **↻ Rebuild** to appear.
- **PAN, address, state and country** from Tally, by a *separate* request in
  `TallyToJson.ps1`. Not added to the master fetch on purpose: an unrecognised field
  name fails the whole collection, and that would have taken the daily voucher sync
  down for the sake of two spreadsheet columns. Empty for everybody until one sync of
  each branch has run — so `/api/clients` counts what is filled per column and the page
  says *"the sheet is not wrong, it is early"* instead of looking broken.

## v2.53 (pipeline) — September 2026 — Every branch syncs before any branch sweeps

The weekly sweep ran inside the branch loop, and did what a long job in a loop always
does: Kolkata's sweep started at 17:20 and was still grinding through August 2025 two
hours later, so **Ahmedabad never got its daily sync at all**.

The sweep is now only *noted* during the loop and run after it. Every branch's
incremental sync finishes first; the sweeps follow, one after another.

The log also says what the sweep is in for — *"it reads every day of the window one at a
time, so expect hours, not minutes"* — because a run that looks stuck is the same shape
as a run that is.

## v2.52 (portal) — September 2026 — The merge suggestions, as a spreadsheet

**⬇ Excel** on the Suggested merges panel writes the list on screen to a workbook, with
the evidence behind every row.

Two hundred suggestions is a review session, not a glance, and it is a session somebody
else often does — the list has to be able to leave the screen. Columns: band, confidence
as a **number** so the sheet sorts by it, both names with their outstanding figures, and
**Why it matched** carrying the reasons verbatim. A reason that reads differently in the
sheet than on the screen would be worse than no sheet.

One thing is lifted out of the evidence into its own column: **Both active at once?**.
Two ledgers billing in the same period are usually two real parties rather than one
renamed, and that is the line a reviewer should stop at. Filters are on by default.

Exports whatever the tier filter is showing, and says so in the filename
(`CDC_SuggestedMerges_certain_20260923.xlsx`).

The browser suite now serves the **real** SheetJS instead of a stub, catches the
download, and reads the workbook back — a stubbed library would have left the one thing
this adds unexercised.

## v2.51 (server, portal) — September 2026 — The Sales Analysis tab arrives with its figures

Opening **Sales Analysis** showed a row of dashes across every year for both
`SALES · SUNDRY DEBTORS` and `PURCHASES · SUNDRY CREDITORS`. Clicking a section filled
it in — so the tab read as "there is no data here" until you happened to click.

The two headline rows took their total from the party tree, and that tree — two thousand
parties over a decade — was fetched only when a section was opened. A section's own total
is now stored in `yoy_summary` (`partyTotals`), which the page already has: the rows fill
on arrival, and nothing extra is fetched.

Stored rather than derived from the P&L lines, because they are not the same figure: a
sale on a voucher carrying no Sundry Debtor is attributed to nobody and so is not in this
total, and `Net + charges` / `Gross` count shipping and GST that the P&L line does not.
The test pins it as the sum of exactly the parties the tree would show, and that a year
emptied of vouchers loses its total rather than keeping a stale one.

**Press ↻ Rebuild once** after this deploys — the totals appear with the first rebuild.

## v2.50 (pipeline) — September 2026 — A weekly sweep, because the incremental has a blind spot

The daily incremental sync asks Tally *what changed since the last run*. An edit it was
never told about — slipped past on a dropped connection, or made before the branch was
first synced — carries an ALTERID below the mark and is **invisible to it for ever**.
It cost a ₹23,423 sale and a ₹2,428 journal on `Vijay Shree Textiles Pvt Ltd -Howrah`,
found only because somebody exported that ledger by hand and compared it.

So with `-Incremental`, **every 7th day the run is now followed by a full re-read of the
whole scan window**. No ALTERID is consulted, so an edit has nothing to hide behind.
Nothing to schedule — it rides on the existing daily task.

- Adds and overwrites only; deletions stay the incremental's reconcile, which runs first.
- Counted in **days elapsed**, not "is it Sunday": the box is not always on, and a sweep
  missed that night would wait another week.
- Recorded **only when the pull reached Mongo**. `TallyToJson.ps1` now exits 3 on any push
  failure, not just a historical one — a sweep that failed and ticked itself off anyway
  would wait a week with the hole intact.
- `-SweepDays 14` / `-SweepDays 0` / `-Sweep` to change, disable, or force it.

The weekly run takes considerably longer than the other six.

## v2.49 (server) — September 2026 — Merging a ledger has to actually bring its money back

Merging an old ledger into its current name is the whole remedy for a ledger no master
defines. It did not work: the outstanding balance classified by the **raw** spelling, so
the old name stayed unclassified, stayed outside Sundry Debtors, and its money stayed out
of outstanding — the merge changed nothing.

It now classifies by the name it **merges into**, the way the fold does (`canonKeys` runs
before `sundryOf` there). The raw name is still tried as a fallback, for a merge pointing
somewhere the master does not know.

Found by asking the obvious question — *after merging these 42, is it fixed?* — of the
code rather than of memory.

## v2.48 (diag) — September 2026 — All 42 of them, in the order to work through

The first run of the new check found **42 ledgers no master defines, carrying ₹61.3 Cr**
between them — the largest being `Citi Bank (Ahmedabad)` at ₹55 Cr on 26 Kolkata
vouchers. The endpoint returned the ten biggest, which is a finding; the list is worked
through in one sitting, which needs all of them.

`/diag/?` now has a **LEDGERS NO MASTER DEFINES** section: every one, with its branch,
how many vouchers use it and what it carries, sorted by money.

`VIVA COSMETICS` turned out to be one customer under three names in sequence —
`VIVA COSMETICS PVT LTD.` (Oct–Dec 2025, in no master), `VIVA COSMETICS` (Jan 2026 on),
and `Viva Cosmetics Private Limited` (Jul 2026 on, under a different group). The bill
allocations prove it rather than suggest it: receipt `BR/128/26-27`, booked against
`VIVA COSMETICS`, settles `CDC/5132`, `5216`, `5441`, `5522`, `5577` and `5623` — every
one raised against the old `PVT LTD.` name. So the ₹18,28,367 the old name appears to be
owed was collected under the new one.

## v2.47 (server, diag) — September 2026 — "Unclassified" is a missing ledger, not a bad group

`VIVA COSMETICS PVT LTD.` classified as **Unclassified** and carried ₹18,28,367. Looking
it up on `/diag/?` found nothing — and that was the whole story: the page searched only
the ledger master, and this name is not in any master. The vouchers use it; Tally has
since renamed or deleted it, and the old entries keep the spelling of the day.

A ledger no master defines has no group, so it cannot be a Sundry Debtor, so it drops out
of outstanding entirely. The one ledger you go to the page to ask about was the one it
could not look up.

The vouchers are now asked too. Such a ledger is **found**, tagged *no master defines it*,
and the row says why — with **how many others are like it and what they carry between
them** (`unknownLedgers`), because one is a curiosity and a habit is a merge session.

The fix for each is the same: merge it into the current name with **🔗 Merge names** on
the portal, and every figure of its follows.

## v2.46 (server) — September 2026 — Two questions, and the verdict answered the wrong one

Run at the file's own date, the audit reported "988 of 1697 parties come out
differently" — which reads as 988 gaps in the data. It is not.

Two different questions live in that page:

- **Does the file still hold anything?** Decided only by what is in the file and *not* in
  the vouchers. Kolkata: **one party, ₹27,232**. Everything else is the vouchers knowing
  more, not less.
- **Do the two net the same, bill for bill?** A different question, and a party settled
  **on account** rather than against its bills answers it no while owing nothing — its
  bills stay open on paper and its balance is square. Culturama is the plain case: bills
  ₹7.27 Cr open, balance ₹55.6 lakh, and both are right.

The verdict now leads with the first figure (`verdict.onlyInTheFile`), describes the
second for what it is, and points at the balance — the figure that has been checked
against Tally directly, a ledger at a time, on `/diag/ledger.html`.

## v2.45 (server) — September 2026 — An opening dated 1 April IS the balance on 31 March

`/diag/outstanding.html` tells you to press **the file's date** for the comparison that
means something. Pressing it returned **zero for every party**.

The openings stand on 1 April 2025 and the bills file was printed 31 March 2025 — the
same instant, and the one date where the two sources can be put side by side at all. The
code compared `openingAsOn <= asOn` and refused them by a single day, leaving a page full
of zeroes that looked like an answer.

An opening stands at the *start* of its day. It now applies from the day before, and the
comparison the page recommends actually runs.

## v2.44 (pipeline) — September 2026 — Re-pull one window, without typing the token

`run_daily.ps1 -From 20260101 -To 20260331` re-reads those days in full and overwrites
each stored voucher with what Tally holds now.

The first thing `/diag/ledger.html` found needed exactly this. `Vijay Shree Textiles Pvt
Ltd -Howrah`: 327 of 328 vouchers agreeing to the rupee, and the whole ₹20,995 difference
in two of them — a journal of ₹2,428 Tally has and we never received, and a ₹23,423 sale
we hold that Tally's ledger no longer shows.

Neither was going to fix itself. The incremental sync only revisits what Tally reports as
**changed since the last run**, so an edit that slipped past once is never looked at
again — the daily sync had run that morning and left both exactly as they were.

It goes through this script so the token stays in the environment where it belongs,
instead of being typed into a command line. It only adds and overwrites: a voucher Tally
has since deleted is removed by the daily sync's own reconcile, not by this, and nothing
outside the window is touched either way. Passing a window turns the incremental sync off
for that run — asking what changed is what missed those days in the first place.

## v2.43 (diag, server) — September 2026 — One ledger, against Tally's own export

New page: **`/diag/ledger.html`**. Export one ledger out of Tally (Alt+F2 for the period,
F1 for Detailed, Alt+E → Current → Excel), drop the file on the page, and it puts the two
lists of vouchers side by side and **names the ones that differ** — in Tally but not
ours, ours but not Tally's, and the ones both hold at different amounts. Matched by
voucher number, which both sides carry. The file is read in the browser; nothing is
uploaded or stored.

A total agreeing proves little and a total disagreeing says nothing about where. This
says where.

Three things the export makes you get right, and each is pinned by a test:

- The **period comes off the letterhead**, not the date boxes — comparing over a wider
  window than the export reports every voucher outside it as ours alone.
- The **closing balance is the balancing entry**, so Tally prints it on the opposite
  side: taken at face value a customer who owes us money reads as owing nothing.
- The **columns are found by their header words**, never by position, because Tally
  moves them between versions.

`/api/yoy/vouchers` gained **`exact=1`**: answer for that ledger alone, without the merged
spellings. Tally prints one ledger at a time, and our sum of three beside its one is a
discrepancy that is not there.

The parser is lifted out of the page by regex and tested where it lives (`npm run
test:export`), the same way `plEngine.js` lifts the dashboard's accounting.

## v2.42 (server, diag) — September 2026 — A balance is struck on a day

`/diag/?` added up every posting a party had, including vouchers dated **after today** —
post-dated cheques, entries made for next week. Tally leaves those out of its closing
balance, so the party read as owing money nobody had billed it for.

Found by `Vijay Shree Textiles Pvt Ltd -Howrah`: ₹74,56,698 here against Tally's
₹71,87,035, while `-Tirupur` on the same page matched to the rupee. One ledger right and
one wrong, from the same opening and the same formula, is what said the difference was in
the vouchers rather than in the method.

Postings now stop at **today**, in the books' own timezone — the server runs in UTC and
India is 5.5 hours ahead, so a UTC "today" would drop a whole morning of entries.

What was dated ahead is **shown, not dropped**: a `Dated ahead` column on the ledger table
and a line under the total. Money on its way is worth seeing; it is just not outstanding
yet. `/api/bills/audit` already stopped at its own date and is unchanged.

## v2.41 (pipeline, server, diag) — September 2026 — The opening stands on the books date

`OPENINGBALANCE` is the balance on the day the **books begin**, and the day is now read
off the company's own `BOOKSFROM` rather than worked out.

The previous version guessed it — 1 April of the financial year the last entry falls in —
because a ledger read in Tally seemed to show ₹66,23,663 where the master stored
₹67,56,324, and the current period was blamed for the difference. The report had been
sitting on a period box nobody had looked at. Asked from 1 April 2025, Tally answers
₹67,56,324 for that ledger, exactly what `OPENINGBALANCE` gives, and opening + every
posting since equals the closing balance Tally prints today.

The guess cost a whole financial year of postings on every ledger at once: Howrah read
₹73,19,696 against Tally's ₹71,87,035, and Tirupur ₹6,54,088 against ₹4,55,687. Both
close to the rupee now.

The request still names no date — naming one makes Tally recompute, which is what wedged
the sync twice — so nothing about the timing changes.

Two guards came with it. A master written by the old pull is flagged, and
`/diag/outstanding.html` says the date was guessed and asks for a re-run rather than
presenting it as Tally's word. And if the oldest voucher held is later than the opening's
day, the months in between are in neither half; the audit now reports that gap
(`opening.gap`) instead of quietly understating every party.

**Re-run the pipeline once for each branch** to replace the stored date.

## v2.40 (pipeline) — September 2026 — An env var is a default, not an override

The port probe went in and immediately did not probe: `CDC_TALLY_URL` was set on the
machine to `http://localhost:9019`, and it **replaced** the list instead of joining it,
so 9001 was never tried — and it put back the `localhost` form that wedges Tally over
IPv6. The same mistake as `-Branches` a few versions ago, in different clothes.

`-TallyUrl` on the command line is a deliberate act and still pins one port. The env var
now goes to the **front of the list** and nothing more: a value set once, on one machine,
must not quietly cancel the search that finds the other branch.

And any `localhost` address is rewritten to `127.0.0.1` — in `run_daily.ps1` and in
`TallyToJson.ps1`, so it holds however the script is called — with the rewrite logged
rather than done behind your back. An old scheduled task should not be able to
reintroduce a hang we have already diagnosed.

## v2.39 (pipeline) — September 2026 — Ask which port serves which company

Two of this week's failed runs were the same mistake in different clothes: a branch
pulled from a port that was not serving it. Once the port belonged to another Tally
entirely; once the company had simply not been reopened after a restart.

`run_daily.ps1` now probes **both usual ports** (9019 and 9001), asks each which
companies it has open, and pulls every company from whichever port is actually serving
it. A company open on **both** is pulled **once**, from whichever answered first — it is
the same company either way. A company open on neither is skipped with a line saying so,
instead of being pulled from the wrong place and stopped by the MinLedgers guard, which
is a guard rather than a plan.

`-TallyUrl` or `CDC_TALLY_URL` still pins one port and skips the probe entirely;
`-TallyUrls` changes the list.

The lookup is `TallyToJson.ps1 -ListCompaniesJson` — the same discovery `-ListCompanies`
prints, as JSON and nothing else — so there is one implementation of it and not two free
to drift apart. It tries once with a ten-second timeout, so probing a dead port costs a
moment rather than fourteen seconds of retries.

## v2.38 (pipeline + server + diag) — September 2026 — Derive the date, and say that it is derived

Naming the current period's own first day timed out too, and the two minutes of Tally
grinding then took the **voucher sync** down with it — the worst outcome available, and
caused by a request that only affects a reporting nicety. Three measurements, and
together they leave one way to do this:

1. Undated, `OPENINGBALANCE` is the balance at the start of the company's **current
   period** — measured against Tally's own ledger screen, to the rupee.
2. Naming **any** date makes Tally recompute; 6,466 ledgers did not answer in two
   minutes, twice.
3. That grinding leaves Tally unable to answer what comes next.

So the request carries no date and is instant, the date is **derived** (1 April of the
financial year the company's last entry falls in), and it is recorded and displayed as
derived — `openingAsOnDerived`, and the comparison page says so in words. A worked-out
date presented as Tally's word is exactly how a whole year gets counted twice.

The timeout drops from 120s to 30s for the same reason as (3): undated answers in about a
second, so anything slower means Tally is computing something we did not ask for, and the
right move is to give up before it wedges the sync.

## v2.37 (pipeline) — September 2026 — Ask for the period Tally already holds

Asking for the books date (v2.36) does not work: Tally recomputes every opening from the
start of the books, and 6,466 Kolkata ledgers did not answer in two minutes.

But the failed attempt settled the question it was chasing. The undated answer is the
balance at the start of the company's **current period** — which is precisely why it is
instant: that is the period Tally is already sitting in. So the date is worked out
(**1 April of the financial year the company's last entry falls in**), stated in the
request, and stored beside the figures, with postings counted from there.

Stating it is what makes it honest rather than a second guess: if Tally's period is not
that day, it recomputes, the request times out, and there are no openings — instead of a
right-looking figure standing on the wrong day.

## v2.36 (pipeline) — September 2026 — Ask Tally which day the opening stands on

Measured on `Vijay Shree Textiles Pvt Ltd -Howrah`, whose books open 1 April 2025: Tally
answered `OPENINGBALANCE` = **₹66,23,663**, which is not the balance on 1 April 2025 at
all — it is the balance on **1 April 2026**, the first day of the company's *current
period*.

We stored it labelled 1 April 2025 and then added postings from 1 April 2025, so FY
2025-26 was counted **twice**, for all 1,027 Kolkata ledgers at once. On that ledger the
year's movement was −₹1,11,666, which is exactly the amount we came out short against
Tally's closing balance.

`SVFROMDATE` is now set to the company's books date and the **same** date is stored with
the figures, so the label cannot disagree with what was asked. A company whose books date
Tally will not give is skipped entirely: an opening balance whose day is a guess is worse
than none. Asking for the books date costs nothing — at the beginning of books the
opening is the stored master figure, with nothing to compute.

**Re-sync both branches**: openings already in the database carry the wrong date.

## v2.35 (server + diag) — September 2026 — Split each ledger into its two halves

Checked one real ledger against Tally: `Vijay Shree Textiles Pvt Ltd -Howrah` closes at
**₹69,60,996** in Tally against our **₹68,49,330** — within ₹1,11,666 on a ₹69 lakh
balance, and a re-sync did not move it, so it is not a timing gap.

There are only two candidates for a difference like that: a **wrong opening** (the
ledger master) or **missing postings** (vouchers we do not hold). The page split those
two halves for the party but not for each ledger, so it could not say which — while
Tally is only ever asked one ledger at a time.

Each ledger row now carries **Opening from Tally · Postings since · What it owes**. One
look says which half to chase.

## v2.34 (server + diag) — September 2026 — Compare one ledger with one ledger

The party check looked like a wild disagreement — ours ₹71,06,616 against the phone's
₹70,064 — and it was neither side being wrong. Two things made them different questions:

- The phone was filtered to **bills over 120 days overdue** (`> 120` under the figure),
  not the party's outstanding at all.
- It showed **one ledger**; this customer carries **three** (`Pvt Ltd`, `-Howrah`,
  `-Tirupur`), and the explainer was adding them up.

So `/diag/` now shows **each ledger's own balance** beside it, and the headline says
plainly that Tally is asked one ledger at a time and the per-ledger figures are what to
compare. A sum of three put beside Tally's one is how two right answers look like a
discrepancy.

## v2.33 (server + diag) — September 2026 — The party explainer says what the party owes

The six ledgers the balance leaves out came to ₹3,57,44,276 against a gap of
₹1,67,45,345 — more than twice it, so "add them all back" is wrong and no subset of six
numbers should be made to fit. One of them, `VIVA COSMETICS PVT LTD.`, comes back as
group **Unclassified**: our ledger table does not know where that account sits, which is
a defect on our side rather than an accounting question.

Aggregates have too many moving parts to settle this — Tally's report semantics, the
group filter, unclassified ledgers. So `/diag/?q=` now answers the question people
actually arrive with: **what does this party owe**, as the opening balance Tally carries
plus every posting since, totalled across every spelling of the name and split by
branch. The two halves are shown apart, because if the total is wrong, which half is
wrong is most of the diagnosis.

One party, checked against Tally, settles whether the arithmetic is sound. The remaining
difference is then about which ledgers are in scope, which is a different question.

## v2.32 (server + diag) — September 2026 — Name what the balance leaves out

Checked against Tally itself on 7 September 2026: receivables ₹91,15,27,343 less
payables ₹54,92,50,483 is **₹36,22,58,458**, against our **₹34,67,31,766** — short by
**₹1,55,26,692**, 4.3%.

There is a specific asymmetry to look at before guessing. Tally's Outstandings counts
every ledger it keeps **bill-by-bill**, whatever group it sits in — advances, deposits,
branch accounts. Our bill netting already does the same. Our *balance* does not: it
counts only Sundry Debtors and Creditors. So every bill-wise ledger outside those groups
is money Tally reports and the balance does not.

`outsideParties` now names each one with the group it sits under and its amount, and
totals them. If that total matches the gap, the gap is explained rather than argued
about — and the fix is then obvious.

## v2.31 (server + diag) — September 2026 — At the wrong date there is no verdict to give

Asked as at today, the comparison reported "Not yet — some parties differ" against a
file Tally printed on **31 March 2025**. Seventeen months stale: of course the parties
differ, they have traded since. The page was crying wolf at the calendar.

`verdict.comparable` is false at any date but the one the file was printed on, and the
banner says so plainly — nothing is being tested, here is what the vouchers and Tally's
openings make outstanding, check *that* against Tally because the file cannot. The
snapshot date keeps its yes-or-not-yet answer, since it is the only date the two sides
can honestly be measured against each other.

With the date finally taking effect, Kolkata's balance came out at **₹34,67,31,766** —
openings as at 1 April 2025 plus every posting since — where the stale-file reading had
said ₹47.82 Cr.

## v2.30 (diag) — September 2026 — Say which date is about to be used

The "as at" box was set to today and the page still answered for 31 March 2025. An
`<input type="date">` hands back an **empty string** unless the browser accepted a
complete date — and an empty string is exactly what makes the page fall back to the
file's own date. A half-entered date therefore changed the question silently, with
nothing on screen to say so.

Two buttons now set it outright — **today** and **the file's date** — and a line under
the box always states the date about to be used, before anything is fetched. The status
line names it too. The date is also read before it is spoken about: `var` hoists, so
asking first and assigning after announced the fallback whatever was typed.

## v2.29 (portal + server) — September 2026 — An inter-branch sale is not a sale

The consolidated P&L was counting sales between the two branches. One unit sells, the
sibling unit buys, and consolidated that is the company trading with itself — neither a
sale nor a purchase.

The elimination dropped only the **branch ledger**, which is right for every other
figure but removes just the counterparty: on an inter-branch invoice the revenue leg was
left standing with nothing on the other side of it. Now a voucher whose **only** party is
a branch has its revenue and purchase legs dropped too.

Narrow on purpose: a voucher carrying a branch ledger *and* a real customer is a
settlement — a client who paid through the other branch — and that revenue was genuinely
earned, so it stays. And a branch's **own** view is untouched: there the sibling is an
outside party and the sale is a real sale.

The year-on-year fold applies the identical rule, and the browser cross-check compares
the two month by month, so the P&L tab and the year-on-year panel cannot drift apart on
it.

## v2.28 (server + pipeline) — September 2026 — One opening date, or none

The first real run printed the opening date twice: `as at 20250401,20250401`. Tally had
answered the field twice and the array travelled all the way to Mongo, where a date
**string** compared against an array matches no voucher at all — so every posting
vanished from the balance and the openings came back alone, dressed up as a balance and
looking entirely plausible. The tell was in the numbers: 1,113 parties agreeing *to the
rupee* with a seventeen-month-old snapshot, which a live balance would not do.

The pipeline flattens the date to one eight-digit string. The server takes the same date
twice as harmless, and refuses two *different* dates outright — picking one would be a
guess about which day the money stands on — saying so instead of half-applying them.

**So Kolkata's ₹43,09,59,088 was the opening balance at 1 April 2025, not what is
outstanding today.** Re-read it after the next pull.

## v2.27 (pipeline) — September 2026 — A bad address fails at once, not five times

`-TallyUrl "http://127.0.0.1:PORT"` — a placeholder pasted in as written — was retried
five times over fourteen seconds, each attempt asking whether Tally was idle at the
Gateway of Tally. It was a question with nothing to do with the problem, buried under
the real message.

A malformed URL is not a passing blip. `-TallyUrl` is checked once at startup now, and
says what is wrong: the port NUMBER Tally serves on, not the word PORT.

## v2.26 (diag) — September 2026 — Ask the comparison for any date

The opening balances arrive as at the company's beginning of books — 1 April 2025 for
Ahmedabad — while the comparison defaults to the day Tally printed the uploaded file,
31 March 2025. A day earlier, so the openings could not be seen at all.

`/diag/outstanding.html` takes an **as at** date now. Blank still means the snapshot
date, which is the only day the two sides can honestly be compared. Any other date drops
the file and answers the question that actually matters: what do the vouchers and Tally's
own openings say is outstanding *now*.

Confirmed on the real company, and it settles the design: **221 openings came back in one
second**, where closing balances had not arrived in five minutes. A stored field costs
what a name costs.

## v2.25 (server + pipeline) — September 2026 — The opening balance, which Tally will actually give

Closing balances are abandoned. Tally has to walk every posting to work one out, and
886 ledgers that come back *by name* in two seconds had not produced their balances in
five minutes — even asked on their own, for parties only.

`OPENINGBALANCE` is a different animal: a **stored** field on the ledger master, typed
in when the ledger was created or carried in when the year was opened, so it costs no
more to read than the name does. And it is exactly the missing half:

```
what a party owes = its opening balance + every posting since
```

The vouchers supply the postings; the opening supplies what was already owed before the
oldest voucher held, which no amount of allocation completeness recovers. Postings are
counted from the day the opening stands on and never earlier, or it would be counted
twice. The date comes from the company's own `BOOKSFROM`, stored alongside as
`openingAsOn` — an opening balance without its date cannot be added to anything.

It is asked for **without** `SVFROMDATE`/`SVTODATE` on purpose: bounded by dates, Tally
computes the figure instead of reading it and the five minutes come back. Still its own
request, tried once, with a failure costing only the openings. `-WithBalances` is gone
with the path it existed for.

## v2.24 (pipeline) — September 2026 — Pass the switch, not "-Switch:False"

`run_daily.ps1` handed `-WithBalances:$WithBalances` to `TallyToJson.ps1`, and the run
died on the spot with "Cannot process argument". `powershell -File` passes arguments
across as plain **text**, so `-WithBalances:False` arrives as something that binds to
nothing at all. The switch is appended only when it is actually on.

## v2.23 (pipeline) — September 2026 — Balances are opt-in, and only for parties

Measured on the real company: **886 ledgers come back by name in two seconds, and had
not produced their closing balances in five minutes.** Tally is slow at balances out of
all proportion to everything else it does, so asking for them can never be part of a
sync anyone waits on.

They are now behind `-WithBalances`, off by default on `TallyToJson.ps1` and
`run_daily.ps1` alike. When asked for, the request covers only the ledgers that can *be*
outstanding — `CHILDOF $$GroupSundryDebtors`, then creditors — one group at a time, once,
with a long timeout; and if it still does not arrive, only the balances are lost. The
voucher sync completed normally through all of this, which is what the previous change
was for.

## v2.22 (pipeline) — September 2026 — Ask for the balances separately, and let -Branches win

Two faults, both visible in one run's log.

**The balance fetch hung the sync — my own doing in v2.20.** Asked alongside the ledger
list, `CLOSINGBALANCE` makes Tally compute every ledger's balance *before it answers at
all*; on a real company that runs past `Post-Tally`'s 180-second timeout, which is
exactly the three-minute gap the log showed, and the whole sync fails with it. It is now
its own request, tried **once** rather than five times, with a failure costing only the
balances — the sync carries on and says so. It is skipped outright when the ledger count
already says the company is not loaded, and `OPENINGBALANCE` is no longer asked for at
all: nothing reads it, and it doubled the work. `Post-Tally` takes an attempt count and
timeout, defaults unchanged.

**`-Branches ahm` ran Kolkata too.** `run_daily.ps1` assigned `CDC_BRANCHES` over the
parameter after the fact, so the env var beat what was typed on the command line — the
log said `branches=kol,ahm` right under a command that asked for one. The env var is a
default now, applied only when `-Branches` was not passed.

## v2.21 (pipeline) — September 2026 — Reach Tally on 127.0.0.1, never localhost

A pull that had been working started failing with "Unable to connect to the remote
server" on every attempt, and Tally itself hung. `netstat` named both halves of it:

```
TCP  [::1]:9019   [::1]:58963  CLOSE_WAIT   27552   <- Tally
TCP  [::1]:58963  [::1]:9019   FIN_WAIT_2    6680   <- PowerShell
```

The connection went over `[::1]`, the **IPv6** loopback — on Windows `localhost`
resolves to IPv6 first — and Tally never closed its end. A socket stuck in `CLOSE_WAIT`
wedges the listener, so every later request reads as unreachable however open the
company is, and the only cure is restarting Tally.

So every script now defaults to the IPv4 loopback, and `pipeline/SETUP.md` gains the
`netstat` reading: nothing listed means the port is wrong or Tally is not acting as a
server; a `CLOSE_WAIT` line means it is wedged and re-running the pull only knocks five
more times.

## v2.20 (server + pipeline) — September 2026 — Ask Tally what a party owes

The balance reading came out three times closer than the bill netting on the total
(₹47.82 Cr against Tally's ₹45.78 Cr, where the bills said ₹51.95 Cr) but barely
better party by party — 423 agreeing instead of 415. The reason is structural, and no
amount of allocation completeness fixes it: **adding vouchers up gives movement since
the oldest voucher held**, April 2015 for Kolkata, not a balance. A customer who
already owed money before that is out of reach.

So the pipeline now fetches Tally's own **OPENINGBALANCE and CLOSINGBALANCE** with the
ledger masters, with `SVFROMDATE`/`SVTODATE` set to the pull's own range so each number
has a known date, and stores them with those dates. Against the right date that is not
an approximation of outstanding — it is outstanding, and the vouchers are needed only
for the ageing.

They arrive with the next pull. Until then the comparison says so plainly rather than
reading their absence as a company that owes nothing.

## v2.19 (server) — September 2026 — Read the balance of parties, not of the whole books

The first run of the balance reading gave a total of **exactly ₹0** across 2,659
"parties" — which is not a company that owes nobody anything, it is every posting in
the books added up. A full set of books nets to zero by double entry, so sweeping in
the sales, bank and expense ledgers buries the parties among them and reports nothing.

Only ledgers that can *be* outstanding are read now: Sundry Debtors and Creditors, plus
whatever the uploaded file itself names, since Tally raises bills against fixed-asset
and commission ledgers too.

Found while fixing it: the fake Mongo's `$project` copied only the `field: 1` entries
and silently dropped computed expressions, so the balance stage produced nothing and
its test passed for the wrong reason. It computes them now, and the fixture gives the
on-account party a real Sundry Debtors group so its zero balance is earned rather than
assumed.

## v2.18 (server + pipeline) — September 2026 — Read the ledger balance, not only the bills

NCTB settled the question. Four export invoices totalling ₹3.08 Cr show `settled: 0`,
so the bill netting called ₹2.48 Cr open — while the party's **ledger balance comes to
exactly zero**. The ₹2.39 Cr receipt of February 2017 was posted without naming a bill,
so there is nothing for the invoices to net against. Tally is right to omit the party.

So the comparison now reads a third figure: each party's ledger balance, every posting
to its name added up, needing no bill references at all. Where the balance agrees and
the bill netting does not, the references are incomplete and the money is fine — and
outstanding should be built on the balance, with the references kept for the ageing.

**Pipeline fix.** `$ba.NAME` must not be used to read a bill allocation's reference:
when Tally emits an allocation with no `<NAME>` child — a receipt posted on account —
PowerShell falls back to `XmlNode.Name` and hands back the tag name, so the guard never
fires and the reference is stored as the literal `"BILLALLOCATIONS.LIST"` with a zero
amount. Read by path instead. The stored rows are harmless (they carry no money) and a
re-pull clears them.

## v2.17 (server) — September 2026 — Sort the outstanding differences by shape

988 differing parties is not a list anyone reads. They are now counted by **kind** —
the vouchers show it open and Tally does not; the vouchers show more paid than billed;
Tally shows it open and the vouchers have nothing; both know it and the figures differ
— each with its money, so a large class of small differences is not mistaken for the
problem.

Within each kind, the tell is a bill reference we hold **only one side of**: an invoice
with no settlement, or settlements against an invoice raised before the vouchers we
hold begin. Every row says how many of its open references are like that, and where
they account for most of a party's difference the answer is about how far back the
vouchers reach rather than about the accounting.

Every party name on the comparison now links straight through to `/diag/?q=`, which
fills the box in and asks — so any row can be taken apart bill by bill without retyping
a name.

## v2.16 (server) — September 2026 — Ask the outstanding comparison the right question

Run against the real data, the first comparison said 1,165 of 1,519 parties disagreed.
Almost none of them did. Three things about the question were wrong, and one thing
about the data was worth separating out:

- **A branch's two files are one expectation.** Tally splits a party between the
  receivable and the payable report by the *sign* of its balance, not by the group it
  sits in — a customer in credit is printed under payables. Comparing file against file
  put the same party on both sides of the answer. Now netted per party per branch.
- **Every ledger carrying an allocation counts**, not only the Sundry Debtors and
  Creditors. Tally lists a bill against whatever ledger it was raised on, so
  fixed-asset purchases and commission accounts appear in the files; filtering by group
  reported the file's own rows as missing money.
- **Ahmedabad cannot be compared at a March 2025 snapshot** — its vouchers start in
  April 2025. All 48 of its bills read as lost. A branch that does not reach the date
  is now set aside with the reason, and named in the verdict.

And the commonest difference of all is not money: a bill raised against one spelling of
a customer and settled against another leaves one ledger over-settled by exactly what
the other reads unpaid. Those are now paired off — by that exact cancellation *and* a
shared word, so unrelated parties that happen to differ by the same amount are not
declared one customer — and handed back as a **merge list** for `🔗 Merge names`. What
is left, `differAfterPairs`, is what is actually about money.

## v2.15 (server) — September 2026 — Does outstanding come out right from the vouchers?

Knowing every bill is *somewhere* in the vouchers is not the same as the figure being
right — an allocation netted the wrong way round leaves every bill present and every
number wrong. `/diag/outstanding.html` puts the two side by side before anything is
switched over.

Both are read at the same instant. The uploaded file is a snapshot Tally printed on one
day, so the vouchers are netted only up to that day — and that day is not the newest
bill's date, which is merely when an invoice was raised. The file says it itself: Tally
computes "overdue by N days" against the day it prints, so **due date + overdue days**
is the print date, taken from whichever day the most rows agree on.

The comparison is **party by party**, not by total: two errors cancel in a total and
cannot in a list of parties. A party in one source and not the other is named and
sided. Asking for a later date shows the reason to stop uploading — the vouchers carry
invoices raised since the file was printed, and the file cannot.

Read-only. Nothing on the Projected page has changed yet.

## v2.14 (server) — September 2026 — A re-typed bill reference is not a missing bill

The measurement came back with two of 4,832 open bills apparently on no voucher, worth
₹51,802. They were on vouchers all along: Tally had **re-typed their references** after
the invoices were raised (`CDC/6715/24-25` → `24-25/7747`), and the uploaded file — a
31 March 2025 snapshot — still named the old ones. Both were in fact settled in
November 2025.

So an unfound reference is now looked for a second way: by the **voucher number** the
reference was copied from, accepted only when an allocation on that voucher is the same
size, so an unrelated voucher sharing a number is never taken for a match. Those come
back as `renamed` — both names shown side by side — and do not count against the
verdict.

With that, the answer is green: every bill the files show open is carried by the
vouchers, and Kolkata's allocations reach back to **April 2015**. The CSV stays on as a
backup of what Tally said in March 2025 — a record, not a fallback: nothing computes a
figure from it, and no code path returns to it when a number looks wrong.

## v2.13 (server) — September 2026 — Measure whether the bills upload is still needed

Fair question after the last fix: if the pipeline pulls everything automatically, why
is anyone exporting a Bills Receivable file from Tally at all? It has pulled bill-wise
allocations with every voucher since August 2026, so the outstanding figure could come
from the vouchers alone — no upload, nothing to go stale, no gap between a snapshot and
a date range.

`/diag/bills.html` measures it rather than assuming it. Two counts: how far back the
vouchers carry allocations, month by month per branch; and every bill the uploaded
files still show **open**, matched by reference against the vouchers — found, not
found, and what the unfound ones are worth, with the first 25 named. The verdict is
stated in words at the top. Zero unfound bills and the upload can be retired; anything
else says exactly what dropping it would cost and which years to re-pull first.

Read-only, and it changes no figure. Also on `/diag/`: a one-click **Copy JSON**, and
the year picker now opens on "every year" — a missing bill sits precisely in the year
nobody is looking at.

---

## v2.12 (server) — September 2026 — /diag names the gap between the bills file and the range

Used in anger on a customer whose two bills were open in Tally and absent here, and it
answered in one search: the uploaded Bills Receivable file was uploaded in **August
2026** but the newest bill *inside* it is **31 March 2025**, while the pages were being
read from **1 April 2026**. The whole of FY 2025-26 falls between the two sources and
appears in neither.

So the section now leads with what a file **covers up to** rather than when it was
uploaded — that is the date that matters — and says the remedy in as many words:
export Bills Receivable again as of today, or widen the range back to where the file
ends. The allocation list also went from 400 rows to 2000: a ten-year customer carries
hundreds, and cutting it short hid the very receipt being looked for, making a settled
bill read as still open.

---

## v2.11 (server) — September 2026 — /diag now explains an outstanding bill too

"Tally says these two bills are open and our site does not show them" has the same
shape as the last question and the same cure: see both sources instead of guessing.

`/diag/` gains a fourth section for one party's bills — **when each Bills CSV was
uploaded** and the newest bill in it, that party's rows in it, and from the vouchers
themselves (every year, whatever range the pages are showing) each bill reference with
what was raised, what was settled and what is still open. Two lists finish it:
references **only in the CSV**, and references **only on vouchers** — the second
meaning the uploaded file is older than the bill and wants re-exporting.

Outstanding is the uploaded CSV **plus the invoices inside the loaded date range**, so
a bill from a year the range does not cover, newer than the snapshot, is in neither.
The section says so in as many words. It also flags that bill-wise allocations exist
only for vouchers pulled since August 2026; older ones settle oldest-bill-first.

The CSV is parsed with the portal's own `parseBillsCSV`, lifted, so the diagnostic
reads the file exactly as the projection reads it.

---

## v2.10 (server) — September 2026 — Year on Year groups a customer where the dashboards do

A ledger NAME can exist in both Tally companies under a different group. The
dashboards settle that with `mergeHierarchies(kolkata, ahmedabad)` — **Kolkata wins,
Ahmedabad fills the gaps** — but the server built the same table with `Object.assign`,
which is **last** wins. A shared name was therefore grouped one way on the P&L and
Sales Analysis pages and another in Year on Year: the customer sat directly under
SALES · SUNDRY DEBTORS in one view and inside a salesperson's group in the other,
which reads as a row that is not there at all.

Found with `/diag/`, on `Carbonlite Print & Publishing` — a name both companies carry.
The server now uses the portal's own `mergeHierarchies`, lifted like `classify` and
`buildTree`, everywhere it builds that table. It also picks up the default group
parents the hand-rolled merge never applied.

**Press ↻ Rebuild once after deploying.**

---

## v2.9 (server) — September 2026 — A page that explains one party's figure

`/diag/` — type part of a customer or supplier name and it says, in plain rows, why
that party's figure is what it is: which ledgers in Tally carry that name and what
group each sits under, what the Year on Year fold has stored for them month by month,
and then **every voucher, with what the fold did with it and why**.

Built for a question that kept costing a conversation: a customer showing in Year on
Year and missing from the date-range view. Three things account for nearly all of it,
and all three are now visible at a glance — the invoice went to a **bigger debtor on
the same voucher**, the voucher has **no revenue leg** (an adjustment journal, counted
for nobody on either page), or the income is **not under Sales Accounts** (in Net +
charges, out of Net (P&L)).

Read-only: it changes no figure and needs no token. The reasons come from the same
`attribution()` the fold itself uses, so they cannot drift from the stored numbers.

---

## v2.8 (server) — September 2026 — Year on Year now honours the party name-merge

A customer entered in Tally under two names — say `Carbonlite Print & Publishing` and
`Carbonlite Print & Publishing (AHD)` — is merged into one by the `🔗 Merge names`
map, and the date-range dashboards have always applied that merge before adding
anything up. **The year-on-year panel did not**, so the same customer appeared whole
on one page and split in two on the other: searching the merged-away name found
nothing by date range while Year on Year still listed it, and per-customer figures
disagreed by a few percent.

The fold now applies the same merge, using the dashboard's own `__cdcCanon` lifted
into the server (GUID first, alias map for an old name the master no longer holds).
Alongside it:

- **Saving the merge map rebuilds every year** — merging two names changes which party
  each year's figures belong to.
- **The drill-down finds every spelling** — vouchers keep the name typed at the time,
  so a merged customer's voucher list now covers the old names too.

Totals were never wrong; the money sat under the wrong customer. **Press ↻ Rebuild
once after deploying.**

---

## v2.7 (portal) — September 2026 — Year on Year opens on Sales Analysis

The year-on-year panel now leads with the **Sales Analysis** view instead of the P&L:
the same two party-anchored sections that page shows — **SALES · SUNDRY DEBTORS** and
**PURCHASES · SUNDRY CREDITORS** — across every financial year, with the same three
measures (Net (P&L) / Net + charges / Gross).

Each section expands the way the Sales Analysis page does — salesperson group, then
the company under it, then the party — and any figure on a party opens the vouchers
behind it, for the year or for a single month. P&L and Cashflow are still there as
tabs; the year columns, the part-year comparison and the month expansion are unchanged.

Server side: a `yoy_party` collection stores the attribution per
branch/section/measure in chunked documents, refreshed by the same partial rebuild
that keeps `yoy_summary` current, and served by `GET /api/yoy/party`. The figures are
checked against the dashboard's own Sales Analysis in Chromium
(`test_yoy_party_fake.js`), party by party.

**After deploying, press ↻ Rebuild once** — the new sections have nothing stored until
a rebuild has run.

---

## v2.6 (voucher) — July 2026 — Item-less invoices synthesise a goods line

A sale/purchase with **no stock items** (an accounting purchase/sale booked
ledger-to-ledger, e.g. `PUR/92/26-27` — job-work, IGST, no inventory; or a voucher
whose items aren't re-synced yet) was drawn as an invoice with an **empty items
table**. Such vouchers keep the **invoice layout** (that is the correct format), and
the goods/service ledger — the largest non-tax/non-round/non-TDS leg — is now
**synthesised into a single line** so the table is never blank. `PUR/92` renders as a
proper supplier invoice: line `Purchase - Job Work 18,00,680.61`, IGST 18%
`3,24,122.51`, Round Off, TDS `-1,801`, total `21,23,002`. Real stock lines always
take precedence when present. New `/voucher/?demo=acctpurchase` sample.

(Supersedes an interim change that routed item-less purchases to the Dr/Cr journal
layout — the invoice layout is the intended format.)

---

## v2.5 (voucher) — July 2026 — Tax-rate % column + Bill of Lading field

Two fields the reference Tax Invoice shows were missing from the printable voucher:

- **HSN-wise tax summary now shows the rate.** The table gained grouped
  **Central Tax** / **State Tax** (and **Integrated Tax** when IGST applies) headers,
  each with a **Rate** + **Amount** sub-column — the CGST/SGST **9%** now prints next
  to each amount (rate derived as tax ÷ taxable value).
- **Bill of Lading/LR-RR No.** added to the meta grid, on a new fourth row alongside
  **Delivery Note Date**, **Despatch Doc No.**, and **Other Reference(s)** — matching
  the reference layout. Extractor reads `BILLOFLADINGNO` / `BILLOFLADINGDATE`;
  `ingest.js` whitelists `billOfLading`, `billOfLadingDate`, `otherReference`.

Verified against the reference for both sales (CDC/2662/26-27) and purchase
(PUR/1337/26-27) via headless render.

---

## v2.4 (voucher) — July 2026 — Purchase-invoice format (supplier orientation)

The printable voucher rendered every invoice in *sales* orientation, so a **purchase**
(e.g. `PUR/1337/26-27` from Sudarshan Paper & Board) came out wrong: CDC as the
letterhead, supplier/buyer names swapped onto each other's addresses, no line items,
and the TDS deduction missing. Confirmed the purchase voucher's tag layout against its
raw Day Book XML.

### Renderer (`voucher/index.html`)
- `isPurchase(v)` detects a purchase (voucher type or a purchase ledger leg). On a
  purchase the invoice is the **supplier's**, so the renderer flips roles: the
  **supplier (party) becomes the letterhead/seller**, **CDC becomes the buyer +
  consignee**, and the signatory reads **"for &lt;supplier&gt;"**. Sales are unchanged.
- Purchase goods/tax legs are Dr (negative) in Tally; amounts now display with the
  correct sign (item, sub-total, round-off), so the item line and Sub Total appear
  instead of being blank/negative.
- **Non-GST charge/deduction ledgers** (e.g. `TDS Payable … 194Q`) now render as their
  own total line (`-2,929`) between Round Off and Total — previously dropped.
- `COMPANY` gains a clean `addr`/`state` for the CDC buyer block. New
  `/voucher/?demo=purchase` sample reproduces the Sudarshan reference exactly.

### Extractor (`pipeline/TallyToJson.ps1`)
- `partyAddress` now reads the party's own **`ADDRESS.LIST`** first (then
  `LEDGERMAILINGADDRESS`, then `BASICBUYERADDRESS`). On a sale that's identical to the
  old source; on a purchase it's the **supplier's** address rather than CDC-the-buyer's
  `BASICBUYERADDRESS` — fixing the name↔address scramble.

---

## v2.3 (portal) — July 2026 — Drill-down View/PDF opens the correct voucher

The drill-down's **View / PDF** buttons identified a voucher by `no + type + date`.
Tally **reuses voucher numbers every financial year**, so a Journal shown for one
date could open a *different* voucher carrying the same number from another year
(e.g. clicking a June-2026 salary journal opened freight Journal #442 from Jul-2025).

- `GET /api/dataset` now **keeps `guid`** on each voucher (still strips `_id`,
  `branch`, `updatedAt`, `details`). It's the only unambiguous voucher id.
- The drill-down row carries `guid`, and `voucherLink` now links by
  `/voucher/?branch=&id=<guid>` when present, falling back to `no+type+date` only
  when a guid is missing. Fixed in both `portal/index.html` and
  `consolidated/index.html`.
- Tests: `test_voucher_details.js` asserts the dataset keeps a matching `guid`;
  `test_e2e_fake.js` updated (`guid` retained, other internal fields still stripped).

---

## v2.2 (pipeline) — July 2026 — Invoice data-sync parity with the Tally print

Branch `claude/invoice-data-sync-ep4ye1`. Closes the gap between the printed
invoice (`/voucher/`) and the reference Tally invoice: fields that were blank or
mis-formatted on CDC/2662/26-27 now match exactly.

Exact Tally tag names were confirmed against the raw Day Book XML export for
CDC/2662/26-27 (not guessed).

### Extractor (`pipeline/TallyToJson.ps1`)
- `xfirst` now falls back to a **descendant** search when the direct child is
  absent — header fields live nested inside `*.LIST` wrappers, so the old
  direct-child-only lookup returned `""` and they printed as `-`.
- **E-way bill no.** read from `EWAYBILLDETAILS.LIST > BILLNUMBER` (the tag is
  `BILLNUMBER`, not `EWAYBILLNUMBER`); **delivery note** + date from
  `INVOICEDELNOTES.LIST > BASICSHIPDELIVERYNOTE` / `BASICSHIPPINGDATE`. Both scoped
  to their wrapper so the generic tag can't match elsewhere.
- New `xall` + `Get-BuyerOrders`, which pulls buyer orders **paired** — order No. N
  lined up with order Date N across the `INVOICEORDERLIST.LIST` rows — so a
  multi-order sale prints `Qtn. No. 6645.2, Qtn. No. 6720.1` against
  `13 Jul 26, 13 Jul 26`.
- Line-item **description** is now the full Tally block: stock item name + every
  `BASICUSERDESCRIPTION` line (incl. the `====` separators the buyer typed) +
  **batch** (`BATCHNAME`).
- Buyer **contact** person/email/mobile are NOT on the voucher — they live on the
  party's **Ledger master**. The masters pull now also fetches
  `LEDGERCONTACT / EMAIL / LEDGERMOBILE / LEDGERPHONE` and emits a
  `master.contacts` map `{ ledgerName: { name, email, mobile } }`.

### API (`server/`)
- `ingest.js`: `cleanDetails` whitelist gains `contactName/Email/Mobile`; new
  `cleanContacts` persists the sanitised `master.contacts` map.
- `server.js`: `GET /api/voucher` **enriches** the Bill-to contact block from the
  party's master contact at request time (fills gaps only; voucher data wins).
  `/api/dataset` still never returns contacts (dashboards stay lean).

### Printable voucher (`voucher/index.html`)
- **Ack Date** and **Buyer's Order date(s)** are now formatted (`20260715` →
  `15 Jul 26`; comma lists handled, duplicates preserved).
- Line **Rate** is normalised (`655.00/Pcs` → `655`) and the **per** column shows the
  primary unit only; the dual-unit tail (`Pcs = 200.000 Kgs`) renders as the
  alternate quantity beside the billed qty (`200 Pcs (200.000 Kgs)`).
- Buyer contact block rendered; the redundant `HSN/SAC:` sub-line under the
  description (already its own column) removed.
- `DEMO_INVOICE` updated to raw Tally-shaped values so `/voucher/?demo=invoice`
  reproduces the reference invoice exactly and acts as a visual regression fixture.

### Tests
- `server/test_voucher_details.js` asserts delivery note, paired buyer order
  no/date, and the three contact fields survive the sanitizer round-trip. All green.

---

## v2.1 (pipeline) — July 2026 — Full voucher detail + printable invoice/journal PDF

Branch `claude/voucher-details-completeness-ne9ejq`. Captures the *whole* voucher
(not just ledger amounts) and adds a Tally-style printable view with a **Download
PDF** button, so a single voucher can be reprinted exactly like the Tally invoice /
journal it came from. Fully backward compatible — the dashboards' data path is
unchanged.

### Extractor (`pipeline/TallyToJson.ps1`)
- `ConvertTo-VoucherObject` now also harvests a **`details`** object from the Day
  Book XML (which already contained it): party GSTIN + mailing name + multi-line
  address + state + place of supply; consignee block; invoice metadata (supplier's
  ref, buyer's order no/date, delivery note, despatch info, destination, **e-way
  bill no**, vehicle no, terms of payment/delivery, IRN/Ack); **narration**; and
  **line items** (`ALLINVENTORYENTRIES.LIST`) with stock item, **HSN/SAC**, qty +
  unit, rate, discount, amount.
- Inventory + narration read from confident tags; header metadata is best-effort
  (Tally's tag names vary by version) and degrades to `""`/`[]` when absent — a
  bare journal simply carries empty extras. JSON depth bumped so nested items
  serialize.

### API (`server/`)
- `ingest.js`: `cleanVoucher` now persists `details` via a new `cleanDetails`
  whitelist (scalars + address lines + item fields), so a rogue payload can't bloat
  the store. Vouchers with nothing extra store no `details` key.
- `GET /api/voucher?branch=&id=<guid>` (or `&no=&type=&date=`) — one voucher with
  full `details`. `GET /api/dataset` now **excludes** `details` (dashboards stay lean).
- New `server/test_voucher_details.js` (`npm run test:voucher`): details round-trip,
  sanitizer, dataset stripping, and the `/api/voucher` id/no/404 paths — all green.

### Portal drill-down integration (`portal/index.html`)
- The ledger drill-down modal (P&L / cashflow → voucher list) gains a **VOUCHER**
  column with **👁 View** + **📄 PDF** buttons on every row. View opens the voucher
  on screen at `/voucher/?branch=&no=&type=&date=`; PDF adds `&print=1`, which
  auto-opens the browser's Save-as-PDF dialog. Shown only in MongoDB
  (API) mode — where a live `/voucher/` + `/api/voucher` exist — and links to the
  configured API base so it works against a remote deployment too. File-upload
  mode hides the button (no live API). Verified end-to-end in Chromium.

### Printable voucher (`voucher/index.html`, served at `/voucher/`)
- **Download PDF** now produces a **real downloaded `.pdf` file** (no print dialog):
  the sheet is rasterised with `html2canvas` and written to an A4 doc with `jsPDF`
  (both vendored locally in `voucher/vendor/` — offline, no CDN). A separate **Print**
  button keeps the vector-quality browser print path. The drill-down **📄 PDF** button
  passes `?print=1`, which auto-downloads on load. Filenames like
  `CDC_Invoice_CDC_2662_26-27_20260715.pdf`.
- Renders a stored voucher as a **Tax Invoice** (header, e-invoice IRN/Ack, meta
  grid, consignee/buyer blocks, HSN line-item table, HSN-wise tax summary, amount in
  words, declaration + signatory) or a **Journal Voucher** (Dr/Cr particulars +
  narration). **Download PDF** = browser print-to-PDF (no external libs → CSP-safe,
  A4, pixel-accurate).
- HSN-wise CGST/SGST/IGST is computed client-side from line items + GST ledger legs
  (Tally's export has no per-HSN breakup). Verified against the two reference PDFs
  (Journal #443 and invoice CDC/2662/26-27) — totals and per-HSN tax reproduce exactly.
- Bundled samples for demo without a DB: `/voucher/?demo=invoice`, `/voucher/?demo=journal`.

---

## v2.0 (pipeline) — July 2026 — Tally → MongoDB automation (testing copy)

Branch `claude/cdc-dashboard-automation-it2ecc`. Adds an automated data pipeline so
the Consolidated and Projected dashboards no longer need manual 4-file uploads.
Existing upload flow is untouched and stays as a fallback.

### Pipeline (`pipeline/TallyToJson.ps1`)
- JSON sibling of `TallyCSV.ps1`: same Tally HTTP-XML gateway calls, but emits the
  **two dashboard-native JSON files** (`<branch>_Master.json` hierarchy,
  `<branch>_Transactions.json` vouchers) instead of 7 CSVs.
- Ledger/party split derived from the group hierarchy — a line is `party_ledgers`
  if its ancestry hits Sundry Debtor/Creditor, Bank, Cash, Bank OD or Branch;
  else `ledgers`. Verified to reproduce the reference `amd` export at **99.977%**
  (the 5 diffs are ambiguous bank-as-party edge lines that change no total).
- Raw Tally signs and `yyyyMMdd` dates preserved. Captures voucher GUID for
  idempotent loads. Optional `-IngestUrl` POST; otherwise writes files for the
  offline loader (Tally RDP box may have no internet).

### API (`server/`, Node + Express + MongoDB)
- `POST /ingest` (idempotent upsert on branch+guid), `GET /api/dataset?from&to&branch`,
  `GET /api/meta`, `/health`. Serves the static dashboards too — one Render service.
- `server/loader.js` pushes the .ps1's JSON files to Atlas from any machine (offline case).
- Content-hash fallback key prevents two distinct same-`(date,type,no)` vouchers
  (a real quirk found in the sample: two Purchase #1954) from colliding.

### Dashboards
- Consolidated (**v1.13.0**) and Projected (**v1.11.0**) gain a **"MongoDB (auto)"**
  source toggle with a **date-range picker (default: 1 Apr current FY → today)**.
  Both feed the *same* `processData` / `buildProjection` — no logic forked.
- Verified end-to-end in a real browser against the `amd` sample: consolidated P&L
  (₹51.06 Cr rev) + cashflow, and projected cashflow both render from the API.

### Deploy
- `render.yaml` blueprint. Secrets (`MONGODB_URI`, `INGEST_TOKEN`) via env, never committed.

---

## v1.7 — June 2026

### Projected Cashflow — IE projection landed at ~2.5 Cr/mo

End state of the IE projection logic after iterating through v1.2 → v1.7:

- **Skip Purchase vouchers** — those bills flow through the creditor outflow cycle, double-count guard (from v1.2).
- **Year-aware monthly bins** — `ieByMonth['YYYYMM']` so multi-FY data doesn't collide (from v1.1).
- **Signed sum** — Cr reversals net off Dr expense within the month.
- **Sign-flip fix** — Tally JSON convention has Dr expense entries as negative; negate before clamping at 0 (from v1.4).
- **Last 3 complete calendar months** — March/Apr/May 2026 when today = Jun 2026 (from v1.1).
- **Non-cash ledger blacklist** — exclude IE legs whose ledger name matches `depreciation`, `provision`, `amortization`, `write off`, `bad debt`. Caught the March 2026 10.45 Cr year-end spike (depreciation + gratuity + audit fee provisions).
- **Diagnostic dump** — `window.__ieDebug` exposes per-month bins, voucher type counts, sample hits, sample skips with reasons, and the full non-cash ledger blacklist for verification.

Result: ~2.5 Cr/month direct-paid IE, matching the historical Apr 2025 – Feb 2026 pattern of 1.5–2.5 Cr/month after excluding the year-end book-closing entries.

### Hosting / deploy hygiene

- **Cloudflare no-store** — `_headers` file added at repo root tells Render's CDN (Cloudflare) not to cache HTML. Fixes the 5-minute stale window after a deploy without needing `?nocache=` query strings.
- **Version badge on all three dashboards** — `v1.x · Last updated dd-mmm-yyyy` green pill on the upload screen of projected, consolidated, and dashboard. Browser-tab title also stamped with the version. Lets the user confirm the live page matches the latest deploy at a glance.

---

## v1.2 — June 2026

### Projected Cashflow — Loosened IE creditor filter

v1.1 excluded any IE voucher that had a Sundry Creditor on either side. In practice this turned out to be too aggressive — in CDC's books almost every IE voucher carries a creditor leg (the payee in a Payment voucher is often classified as a Sundry Creditor), so the filter zeroed out the entire IE projection.

The clean double-count only happens for **Purchase vouchers** — those always create a Sundry Creditor bill that will be settled via the creditor outflow cycle. For all other voucher types (Payment, Cash Voucher, Journal, etc.) the creditor leg is the payee being paid right now, not a future bill, so IE should count.

Filter is now simply `vt !== 'Purchase'`. IE projection should reflect actual salary, electricity, bank charges, interest, rent and similar direct cash payments.

---

## v1.1 — June 2026

### Repo Structure

Removed duplicate root files (`cdc-projected-cf.html`, `cdc-consolidated.html`, `cdc-dashboard-v2.html`). Render serves from `projected/index.html`, `consolidated/index.html`, `dashboard/index.html`, and those are now the single source of truth. Future edits go directly to the subdirectory files — no manual sync step.

### Projected Cashflow (`projected/index.html`)

#### Indirect Expense Projection — Three Combined Fixes
The IE rolling average had three independent bugs that together inflated the projected outflow well above the actual run rate (e.g. 7.88 Cr projected vs ~3 Cr actual monthly):

1. **Year-blind binning** — `mk()` indexed by month only (`(m-4+12)%12`), so Mar 2025 and Mar 2026 collapsed into the same bucket. With multi-FY data (Apr 2025 – Jun 2026), the loop scanning backward from March would pick FY 25-26 Q4 numbers (bonus/gratuity/year-end spike) and never reach the recent FY 26-27 months. Replaced `ieM[0..11]` with `ieByMonth['YYYYMM']`.

2. **`Math.abs` on every leg** — A Cr reversal entry (-50k) was being added as +50k, treating reversals as additional expense. Switched to signed sum; reversals now correctly net off the original Dr entry within the same month.

3. **Sundry-creditor double-count** — Indirect expense bills booked via Purchase or Journal vouchers with a Sundry Creditor leg (sundry spares, repairs, professional fees etc.) were counted both in the creditor outflow projection and again in IE. Skip IE accumulation when any Sundry Creditor is on either `party_ledgers` or `ledgers`. IE now holds only cash-paid-direct expenses (salary, electricity, interest, bank charges, rent, journal accruals without a creditor leg).

The averaging logic also changed: instead of scanning month bins backward from March, we now pick the 3 calendar months immediately preceding the current (partial) month, so the projection reflects the real recent run rate.

---

## v1.0 — March 2026

### Projected Cashflow (`cdc-projected-cf.html`)

#### Features Added
- **Bill-wise outstanding** — Uses Tally Bills Receivable/Payable CSVs as opening balance with individual invoice dates
- **Combined FIFO** — Opening bills + this year's invoices merged chronologically, receipts matched oldest-first
- **Timeline FIFO** — Handles advance payments (payment before invoice) by accumulating advance credit
- **Avg days cascade** — Own → Group → Company fallback with colored badges
- **360-day cutoff** — Excludes parties with avg >360d or no payment history
- **Stale bill exclusion** — Individual bills >360d old excluded if party has weak payment pattern
- **Editable days** — Click any party's day badge to override, instant recalculation
- **Exclude/include toggle** — Per-party exclusion with strikethrough display
- **Full hierarchy grouping** — Collapsible tree matching Tally's Sundry Debtors/Creditors structure
- **As-of date** — Set to any date to backtest predictions; vouchers after that date excluded
- **Indirect expenses** — Rolling 3-month average projected forward
- **Excel export** — Respects group open/closed state, shows excluded parties separately
- **Save/Load overrides** — Download overrides as JSON, reload next session
- **localStorage backup** — Browser auto-saves overrides (per-device)
- **Clear overrides** — One-click reset of all day changes and exclusions

#### Receipt Sources (Debtor)
- Bank Receipt / Receipt vouchers
- PCFC Journals (loan Cr + debtor Dr in party_ledgers)
- Branch Settlement Journals (debtor Dr + branch Cr, no loan)
- Credit Notes (debtor Dr = cancels invoice)

#### Payment Sources (Creditor)
- Bank Payment / Payment / Cash Payment vouchers
- Creditor Journals (creditor Cr in party_ledgers = agent payments)
- Creditor Journals (creditor Cr in ledgers field)
- Debit Notes (creditor Cr = invoice cancellation)

#### Bug Fixes
- **Manugraph advance** — Negative amounts in bills CSV treated as advances/payments, not invoices
- **Dr suffix parsing** — "-54602328.00 Dr" correctly parsed as advance of 5.46 Cr
- **Eco Jute Credit Notes** — 31L of Credit Notes were not entering FIFO, inflating outstanding
- **Insight Print advance** — Payment before invoice now creates advance credit in timeline FIFO
- **Airlines agent journals** — Creditor Cr (negative) in journals = payment closure, not Dr
- **Debit Note sign** — Creditor is Cr (negative) in Debit Notes, not Dr

---

### Consolidated Dashboard (`cdc-consolidated.html`)

#### Features Added
- **4-file upload** — Kolkata + Ahmedabad hierarchy and voucher JSONs
- **Auto inter-branch elimination** — Detects Branch/Divisions group, eliminates from P&L and Cashflow
- **Ahmedabad voucher type handling** — Cash Voucher, Receipt/Payment mapped correctly

#### Cashflow (Approach G — Daybook Simulation)
- Direction from voucher type, not sign
- PCFC Journal handling (loan Cr + debtor Dr)
- Branch Settlement Journals (debtor Dr + branch Cr)
- Creditor Journal payments (creditor Cr)
- Debit Notes (creditor Cr)

#### P&L Fixes
- **Removed Math.abs()** — Raw signed values preserved per month
- **Agency Comm 27.5%** — Was showing 12.16 Cr (double-counted via abs), now correctly nets to 0
- **GP/NP formula** — Changed from `rev - purch - exp` to `rev + purch + exp` (signs already correct)
- **Journal P&L entries** — All voucher types processed including Journals with P&L accounts

#### Excel Export
- Respects expanded/collapsed group state via expandRegistry
- Pass open state directly to export function (not relying on stale global)

---

### Single Branch Dashboard (`cdc-dashboard-v2.html`)

#### Same fixes as Consolidated
- Removed Math.abs() from P&L
- Fixed GP/NP formula
- Excel export respects group state

---

## Architecture Decisions

### Why bill-wise outstanding instead of flat opening balance?
- Flat OB (one amount per party dated 1 Apr) gives no invoice-level granularity
- Old invoices (2021, 2022) with any avg days < 365 all project to current month
- Bill-wise gives exact invoice dates → FIFO produces accurate payment day calculations
- Bills overdue >360d can be individually excluded without losing recent bills

### Why timeline FIFO instead of separate invoice/receipt matching?
- Handles advance payments (payment arrives before invoice)
- Advances accumulate as credit, absorbed by future invoices
- Prevents phantom outstanding when payments precede invoices (Insight Print, Manugraph)

### Why not use Tally's "Overdue by days" column?
- We calculate our own avg days from actual receipt patterns
- Tally's overdue is based on due date, not actual payment behavior
- Our FIFO-derived avg is more predictive of future behavior

### Why multiple receipt sources?
- CDC's export business routes payments through PCFC loans (bank receipt → loan, journal → debtor)
- Ahmedabad clients pay to Kolkata bank (branch settlement journals)
- Travel agent pays airlines via multi-party journals
- Without capturing all sources, debtor/creditor outstanding is inflated
