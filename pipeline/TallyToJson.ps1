<#
    TallyToJson.ps1
    ---------------
    Pulls Tally masters + Day Book over a date range and writes TWO JSON files in
    the exact shape the CDC dashboards consume:

        <Branch>_Master.json        { "ledgers": { name: group }, "groups": { name: parent|null } }
        <Branch>_Transactions.json  [ { date, party, no, type, ledgers:{}, party_ledgers:{} }, ... ]

    This is the JSON equivalent of the original CSV extractor (Get-TallyDayBook-CSV.ps1).
    Same gateway calls, same Tally gotchas handled (see Tally_Extraction_Documentation.md),
    but the output is the dashboard's native format instead of 7 CSVs.

    It can also POST the two files straight to the ingest API so they land in MongoDB.
    If the Tally box has no outbound internet, leave -IngestUrl empty: the files are
    written to -OutDir and a separate machine can push them with server/loader.js.

    KEEP THIS FILE PURE ASCII (PowerShell 5.1 misreads UTF-8 without BOM; see doc 5.9).

    RUN (historical backfill, 1 Apr -> today):
        powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 `
                   -FromDate 20250401 -ToDate 20260716 -Branch ahm `
                   -Company "CDC PRINTERS PVT LTD. (Ahmedabad) - 2025-26"

    RUN (which companies/years does this Tally hold?):
        powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -ListCompanies

    RUN (back-fill ONE old financial year - note -Historical):
        powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 `
                   -Historical -FromDate 20150401 -ToDate 20160331 -Branch kol `
                   -Company "CDC PRINTERS 2015-16" `
                   -IngestUrl "https://your-api.onrender.com" -IngestToken "SECRET"
        (for every year in one go, use run_backfill.ps1 instead)

    RUN (balances + voucher types ONLY, no vouchers - minutes, not hours):
        powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 `
                   -BalancesOnly -Historical -FromDate 20190401 -ToDate 20200331 -Branch kol `
                   -Company "CDC PRINTERS 2019-20" `
                   -IngestUrl "https://your-api.onrender.com" -IngestToken "SECRET"
        Stores that company-year's opening and closing balance of every ledger, the chart
        of accounts as it stood, and the voucher-type master - what a trial balance as on
        any date in that year is built from and checked against. Drop -Historical for the
        LIVE company. (for every old year in one go: run_backfill.ps1 -BalancesOnly)

    RUN (the wrong company went into a branch - wipe it and re-ingest clean):
        powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 -Reset `
                   -FromDate 20250401 -ToDate 20260820 -Branch kol `
                   -Company "CDC PRINTERS 2025-26" `
                   -IngestUrl "https://your-api.onrender.com" -IngestToken "SECRET" -ChunkSize 1000
        A plain re-push does NOT undo it: the other company's vouchers carry their own
        GUIDs, so nothing overwrites them and the branch keeps BOTH companies. -Reset
        clears -FromDate..-ToDate for that branch (plus its master and sync mark) once
        the Tally pull has succeeded, then pushes. -ResetAll clears every date instead.
        Do the same for the other branch, then check /api/meta.

    RUN (daily incremental - just yesterday/today, appended into Mongo):
        powershell -ExecutionPolicy Bypass -File .\TallyToJson.ps1 `
                   -FromDate 20260716 -ToDate 20260716 -Branch ahm `
                   -IngestUrl "https://your-api.onrender.com" -IngestToken "SECRET"
#>
param(
    [string]$FromDate    = "20250401",
    [string]$ToDate      = (Get-Date).ToString('yyyyMMdd'),
    [string]$TallyUrl    = "http://127.0.0.1:9001",   # IPv4 loopback on purpose:
                                                     #   localhost resolves to IPv6 ::1 first on
                                                     #   Windows, and Tally answers over IPv4 far
                                                     #   more reliably -- an IPv6 request can leave
                                                     #   its socket in CLOSE_WAIT, wedging the
                                                     #   listener until Tally is restarted.
    [string]$Company     = "CDC PRINTERS 2025-26",
    [ValidateSet('kol','ahm')]
    [string]$Branch      = "ahm",
    [string]$OutDir      = "$env:USERPROFILE\Desktop\tally_export",
    [string]$IngestUrl   = "",           # e.g. https://cdc-api.onrender.com  (empty = write files only)
    [string]$IngestToken = "",           # shared secret; sent as x-ingest-token header
    [switch]$EmitCsv,                    # also write the original 7 CSVs (off by default)
    [switch]$Incremental,                # ALTERID-based true-incremental sync (needs -IngestUrl)
    [switch]$Historical,                 # pulling an OLD financial-year company: merge its master
                                         #   instead of replacing the live one (see run_backfill.ps1)
    [switch]$BalancesOnly,               # pull masters + per-year opening/closing balances +
                                         #   voucher types and push them WITHOUT any vouchers.
                                         #   For giving an already back-filled year the balances
                                         #   a trial balance needs, in minutes instead of hours.
    [switch]$ListCompanies,              # print the companies this Tally knows about, then exit
    [switch]$ListCompaniesJson,          # the same, as JSON on stdout and nothing else, so a
                                         #   caller can decide which port serves which company
    [switch]$Reset,                      # wipe this branch over -FromDate..-ToDate in MongoDB before
                                         #   pushing. Use after the WRONG company was pulled into a
                                         #   branch: those vouchers carry the other company's GUIDs,
                                         #   so a plain re-push leaves BOTH companies in the branch.
    [switch]$ResetAll,                   # same, but wipes every voucher of the branch, not just the
                                         #   date range (also drops any back-filled years).
    [switch]$AllowBranchMismatch,        # skip the -Branch vs -Company city check below
    [switch]$DryRun,                     # incremental: print the plan, don't pull detail or post
    [int]$ChunkSize  = 2000,             # vouchers per /ingest POST. A full-year pull is far too big
                                         #   for one body (413); lower this if you still see 413.
    [int]$MinLedgers = 50,               # safety floor: abort if the company returns fewer ledgers
    [string]$VoucherNos = ""             #   (means it isn't loaded in this Tally). Set 0 to disable.
)                                        # targeted: only re-sync these exact voucher no(s), comma-
                                         # separated (e.g. "PUR/1337/26-27,PUR/2269/26-27"). Finds
                                         # each one's date, re-pulls just those, upserts via -IngestUrl.

$ErrorActionPreference = "Stop"

if ($ChunkSize -lt 1) { throw "-ChunkSize must be at least 1." }

# ---- guard: -TallyUrl has to be a real address ------------------------------
# A malformed URL is not a passing blip, so it must not be retried like one: a
# placeholder left in by mistake ("http://127.0.0.1:PORT") otherwise fails five times
# over fourteen seconds, each time asking whether Tally is idle at the Gateway -- a
# question that has nothing to do with it. Say what is actually wrong, once.
try { $null = [System.Uri]$TallyUrl } catch {
    throw ("-TallyUrl '{0}' is not a valid address. Expected something like " +
           "http://127.0.0.1:9019 -- with the PORT NUMBER your Tally serves on " +
           "(TallyPrime: F1 > Settings > Connectivity), not the word PORT.") -f $TallyUrl
}
if (-not ([System.Uri]$TallyUrl).IsAbsoluteUri) {
    throw "-TallyUrl '$TallyUrl' is missing its scheme. Write it as http://127.0.0.1:9019"
}
# localhost resolves to the IPv6 loopback first on Windows, and Tally answers over IPv4
# far more reliably -- an IPv6 request can leave its socket in CLOSE_WAIT, wedging the
# listener until Tally is restarted. Corrected here rather than refused, so an old
# scheduled task or environment variable cannot quietly reintroduce it, and said out
# loud so nobody wonders why the address in the log is not the one they typed.
if ($TallyUrl -match '^(https?://)localhost(:\d+)?(/.*)?$') {
    $fixedUrl = $TallyUrl -replace '://localhost', '://127.0.0.1'
    Write-Host ("  -TallyUrl {0} -> {1} (localhost resolves to IPv6 first, which wedges Tally)" -f $TallyUrl, $fixedUrl)
    $TallyUrl = $fixedUrl
}

# ---- guard: a reset needs somewhere to push and a full pull to refill with ----
# -Incremental posts only what changed since the last ALTERID, which after a wipe
# is not enough to rebuild the branch. Clear it with a full-range run instead.
if (($Reset -or $ResetAll) -and -not $IngestUrl) {
    throw "-Reset needs -IngestUrl: it clears the branch in MongoDB, which only the API can do."
}
if (($Reset -or $ResetAll) -and $Incremental) {
    throw "-Reset cannot be combined with -Incremental. Re-run the full range without -Incremental."
}
if (($Reset -or $ResetAll) -and $VoucherNos) {
    throw "-Reset cannot be combined with -VoucherNos: that pulls a few vouchers, not the whole range."
}

# ---- guard: -Branch must match the company being pulled --------------------
# A -Branch/-Company mismatch is silent and expensive. The other company's
# vouchers carry their own Tally GUIDs, so they do not replace anything -- they
# ADD to the branch, and every dashboard figure becomes the sum of two companies
# until someone deletes them again (-Reset). The company name is the only clue
# available before the pull, so use it: a name that says which city it is must
# agree with -Branch. A name that says nothing (the Kolkata company is just
# "CDC PRINTERS 2025-26") is left alone. -AllowBranchMismatch overrides.
if (-not $AllowBranchMismatch) {
    $coLower = $Company.ToLower()
    if ($coLower.Contains('ahmedabad') -and $Branch -ne 'ahm') {
        throw ("-Company '{0}' is the Ahmedabad company but -Branch is '{1}'. That would pour Ahmedabad's vouchers into the '{1}' branch, on top of what is already there, and only -Reset could undo it. Use -Branch ahm (or -AllowBranchMismatch if the name is misleading)." -f $Company, $Branch)
    }
    if (($coLower.Contains('kolkata') -or $coLower.Contains('calcutta')) -and $Branch -ne 'kol') {
        throw ("-Company '{0}' is the Kolkata company but -Branch is '{1}'. That would pour Kolkata's vouchers into the '{1}' branch, on top of what is already there, and only -Reset could undo it. Use -Branch kol (or -AllowBranchMismatch if the name is misleading)." -f $Company, $Branch)
    }
}

# ---- guard: a balances-only run pulls no vouchers, so it cannot be any voucher mode ----
if ($BalancesOnly -and ($Incremental -or $VoucherNos -or $Reset -or $ResetAll)) {
    throw "-BalancesOnly pulls balances and no vouchers: it cannot be combined with -Incremental, -VoucherNos, -Reset or -ResetAll."
}

# ---- guard: historical pulls must never drive the incremental machinery ----
# ALTERID is a per-COMPANY counter and sync_state stores one high-water mark per
# BRANCH. Running -Incremental against an old financial-year company would write
# that company's alterIds into the branch's high-water mark, and the next live
# sync would then skip every real change below it. A back-fill is always a full
# pull that upserts by GUID.
if ($Historical -and $Incremental) {
    throw "-Historical cannot be combined with -Incremental: an old company's ALTERID counter would corrupt the branch's sync high-water mark. Use a full pull (-Historical -FromDate ... -ToDate ...)."
}

# Windows PowerShell 5.1 defaults to TLS 1.0/1.1, but modern hosts (Render, Atlas
# API, etc.) require TLS 1.2+. Without this, HTTPS calls fail with "Could not
# create SSL/TLS secure channel" -- which makes the sync-state fetch fall back to
# lastAlterId=0 (re-pulling EVERY date) and the final /sync POST silently fail.
try {
    [Net.ServicePointManager]::SecurityProtocol = `
        [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    if ([Enum]::GetNames([Net.SecurityProtocolType]) -contains 'Tls13') {
        [Net.ServicePointManager]::SecurityProtocol = `
            [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls13
    }
} catch { Write-Warning ("Could not raise TLS to 1.2: {0}" -f $_.Exception.Message) }

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

# Days the Day Book would not answer for. A failed day used to return an empty list and
# be indistinguishable from a day with no entries, so a year could be marked done with a
# hole in it. They are collected, tried once more at the end, and whatever still fails is
# reported, sent to the server with the period it belongs to, and fails the run.
$script:FailedDays = New-Object System.Collections.ArrayList

# ---- helpers (unchanged from the CSV extractor) ----
function xval($node) {
    if ($null -eq $node) { return "" }
    if ($node -is [System.Xml.XmlElement]) { $t = $node.InnerText } else { $t = "$node" }
    return ($t -replace "[\x00-\x1f]","").Trim()
}
function ToAmount($s) {
    $c = ("$s" -replace "[^0-9.\-]",""); $n=0.0
    [double]::TryParse($c,[ref]$n)|Out-Null; return [math]::Round($n,2)
}
function Post-Tally([string]$body, [int]$Attempts = 5, [int]$TimeoutSec = 180) {
    # TallyPrime's HTTP gateway only answers while Tally is idle at the "Gateway of
    # Tally" screen; a momentarily-open menu/dialog makes the request fail. Retry a
    # few times so a brief blip doesn't abort the whole run.
    $r = $null; $attempt = 0; $max = $Attempts
    while ($true) {
        $attempt++
        try {
            $r = Invoke-WebRequest -Uri $TallyUrl -Method Post -Body $body `
                 -ContentType "text/xml;charset=utf-8" -UseBasicParsing -TimeoutSec $TimeoutSec
            break
        } catch {
            if ($attempt -ge $max) { throw }
            $wait = 2 * $attempt
            Write-Warning ("  Tally request failed (attempt {0}/{1}) - retrying in {2}s. Is Tally idle at 'Gateway of Tally'? [{3}]" -f $attempt, $max, $wait, $_.Exception.Message)
            Start-Sleep -Seconds $wait
        }
    }
    $s = $r.Content -replace "[\x00-\x08\x0b\x0c\x0e-\x1f]","" `
                    -replace "&(?!(amp|lt|gt|quot|apos|#[0-9]+|#x[0-9a-fA-F]+);)","&amp;"
    return $s
}
# Recursively gather every (ledger, amount) posting in a voucher. This must catch
# BOTH top-level *LEDGERENTRIES.LIST AND *ACCOUNTINGALLOCATIONS.LIST: for a
# sales/purchase voucher WITH stock items, the revenue/purchase ledger lives
# nested under ALLINVENTORYENTRIES.LIST > ACCOUNTINGALLOCATIONS.LIST, not at the
# top level. Reading only top-level entries silently drops the sales/purchase
# amount (keeping just tax + party) and understates revenue/COGS.
function Collect-Postings($node, $list) {
    foreach ($c in $node.ChildNodes) {
        if ($c.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
        $nm = $c.Name
        if (($nm -like "*LEDGERENTRIES.LIST") -or ($nm -like "*ACCOUNTINGALLOCATIONS.LIST")) {
            $ln = xval $c.LEDGERNAME
            if ($ln) {
                $amt = ToAmount (xval $c.AMOUNT)   # raw Tally sign: -ve = Dr, +ve = Cr
                [void]$list.Add([PSCustomObject]@{ Ledger = $ln; Amount = $amt })
                continue   # leaf posting - don't descend into its bill/cost allocations
            }
        }
        if ($c.HasChildNodes) { Collect-Postings $c $list }
    }
}
# Recursively gather every bill-wise allocation attached to a ledger posting.
# Tally nests these as *LEDGERENTRIES.LIST > BILLALLOCATIONS.LIST, one per bill the
# posting touches. Each carries the bill reference NAME (e.g. "CDC/7037/25-26"), the
# BILLTYPE ("New Ref" = a new bill the invoice creates, "Agst Ref" = settles an
# existing bill, "Advance"/"On Account" = unlinked), and the signed AMOUNT applied to
# that bill. Capturing these lets the dashboard settle a receipt against the exact
# bill it was posted against, instead of guessing oldest-first (date FIFO).
function Collect-BillAllocs($node, $list) {
    foreach ($c in $node.ChildNodes) {
        if ($c.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
        $nm = $c.Name
        if ($nm -like "*LEDGERENTRIES.LIST") {
            $ln = xval $c.LEDGERNAME
            if ($ln) {
                foreach ($ba in $c.SelectNodes("BILLALLOCATIONS.LIST")) {
                    # $ba.NAME must NOT be used here. When Tally emits an allocation
                    # element with no <NAME> child -- a receipt posted on account, say
                    # -- PowerShell falls back to XmlNode's own Name property and hands
                    # back the tag name, so the guard below never fires and the bill
                    # reference is recorded as the literal "BILLALLOCATIONS.LIST" with
                    # a zero amount. Ask for the child element by path instead.
                    $bn = xval $ba.SelectSingleNode("NAME")
                    if (-not $bn) { continue }
                    [void]$list.Add([PSCustomObject]@{
                        ledger = $ln
                        ref    = $bn
                        type   = xval $ba.BILLTYPE
                        amount = ToAmount (xval $ba.AMOUNT)   # raw Tally sign: -ve = Dr, +ve = Cr
                    })
                }
                continue   # leaf posting - its bills are captured; don't descend further
            }
        }
        if ($c.HasChildNodes) { Collect-BillAllocs $c $list }
    }
}
# ---- full voucher detail (for the printable invoice / journal PDF) -----------
# Tally's Day Book XML export already returns the complete voucher tree - the
# dashboards only ever consumed the ledger amounts. This block harvests the rest
# (party GSTIN/address, invoice metadata, e-way bill, narration, and the stock
# item lines with HSN/qty/rate/amount) into a "details" object so the portal can
# reprint a voucher exactly like Tally does. Every field degrades to "" / [] when
# the node is absent, so a bare journal voucher just carries empty extras.
# First non-empty of several candidate child tags (Tally spells fields several ways).
# Tries a DIRECT child first (fast + unambiguous), then falls back to a DESCENDANT
# anywhere in the voucher subtree. Many header fields (e-way bill, buyer's order,
# delivery note) live nested inside *.LIST wrappers, so a direct-child-only lookup
# silently returned "" for them -- that's why they were blank on the printed invoice.
# Tally writes a boolean as "Yes"/"No", and older builds as "1"/"0". Anything else --
# an empty string, a missing tag -- is NOT a yes: a flag we failed to read must never
# read as "this voucher is cancelled" and delete a real sale from every total.
function IsYes($s) {
    $t = "$s".Trim().ToLower()
    return ($t -eq "yes" -or $t -eq "true" -or $t -eq "1")
}
function xfirst($node, [string[]]$names) {
    foreach ($n in $names) {
        $c = $node.SelectSingleNode($n)
        if ($c) { $t = xval $c; if ($t) { return $t } }
    }
    foreach ($n in $names) {
        $c = $node.SelectSingleNode(".//$n")
        if ($c) { $t = xval $c; if ($t) { return $t } }
    }
    return ""
}
# Every non-empty descendant value across the candidate tags, in document order.
# Duplicates are KEPT (two order rows can share a date -> "13 Jul 26, 13 Jul 26").
function xall($node, [string[]]$names) {
    $vals = New-Object System.Collections.ArrayList
    foreach ($n in $names) {
        foreach ($c in $node.SelectNodes(".//$n")) {
            $t = xval $c
            if ($t) { [void]$vals.Add($t) }
        }
    }
    return $vals.ToArray()
}
# Collect the text of every child element under the first matching *.LIST wrapper
# (used for multi-line address blocks). Returns a string array.
function xaddress($node, [string[]]$listNames) {
    $lines = New-Object System.Collections.ArrayList
    foreach ($ln in $listNames) {
        foreach ($wrap in $node.SelectNodes($ln)) {
            foreach ($child in $wrap.ChildNodes) {
                if ($child.NodeType -eq [System.Xml.XmlNodeType]::Element) {
                    $t = xval $child
                    if ($t) { [void]$lines.Add($t) }
                }
            }
        }
        if ($lines.Count -gt 0) { break }
    }
    return $lines.ToArray()
}
# Pull the stock-item lines. Each ALLINVENTORYENTRIES.LIST is one invoice row.
function Get-InventoryItems($v) {
    $items = New-Object System.Collections.ArrayList
    $i = 0
    foreach ($inv in $v.SelectNodes(".//ALLINVENTORYENTRIES.LIST")) {
        $name = xfirst $inv @("STOCKITEMNAME","STOCKITEM")
        $amt  = ToAmount (xfirst $inv @("AMOUNT"))
        # Skip empty wrappers (some vouchers carry a trailing blank entry).
        if (-not $name -and $amt -eq 0) { continue }
        $i++
        $hsn  = xfirst $inv @("GSTHSNNAME","HSNMASTERNAME","HSNCODE","HSN")
        $rate = xfirst $inv @("RATE")                 # e.g. "655.00/Pcs"
        $qtyRaw = xfirst $inv @("BILLEDQTY","ACTUALQTY")   # e.g. "200 Pcs" or "200.0 Kgs"
        # Split a Tally quantity like "200.0 Pcs" into number + unit (best effort).
        $qtyNum = ""; $qtyUnit = ""
        if ($qtyRaw) {
            $m = [regex]::Match($qtyRaw, "^\s*(-?[0-9.,]+)\s*(.*)$")
            if ($m.Success) { $qtyNum = $m.Groups[1].Value; $qtyUnit = $m.Groups[2].Value.Trim() } else { $qtyNum = $qtyRaw }
        }
        $disc = xfirst $inv @("DISCOUNT")
        # Build the full description block exactly like the Tally invoice prints it:
        # stock item name, then any user description line(s), then the batch name.
        # (These live nested under the inventory entry, hence xall's descendant scan.)
        $descLines = New-Object System.Collections.ArrayList
        if ($name) { [void]$descLines.Add($name) }
        foreach ($u in (xall $inv @("BASICUSERDESCRIPTION","USERDESCRIPTION"))) { [void]$descLines.Add($u) }
        $batch = xfirst $inv @("BATCHNAME")
        if ($batch) { [void]$descLines.Add("Batch : " + $batch) }
        $desc = ($descLines -join "`n")
        [void]$items.Add([ordered]@{
            slNo = $i; description = $desc; hsn = $hsn;
            qty = $qtyNum; unit = $qtyUnit; rate = $rate;
            disc = $disc; amount = $amt
        })
    }
    return $items.ToArray()
}
# Buyer's order details are one row per referenced order, each in its own wrapper
# (a sale can settle several quotations/orders). Pull them PAIRED so order No. N
# lines up with order Date N, then join with ", " for the invoice's two columns.
function Get-BuyerOrders($v) {
    $nos = New-Object System.Collections.ArrayList
    $dts = New-Object System.Collections.ArrayList
    foreach ($wrap in @("INVOICEORDERLIST.LIST","BASICORDERDATES.LIST")) {
        foreach ($ord in $v.SelectNodes(".//$wrap")) {
            $on = xfirst $ord @("BASICPURCHASEORDERNO","BASICORDERREF")
            $od = xfirst $ord @("BASICORDERDATE")
            if ($on -or $od) { [void]$nos.Add($on); [void]$dts.Add($od) }
        }
        if ($nos.Count -gt 0) { break }
    }
    return @{ no = ($nos -join ", "); date = ($dts -join ", ") }
}
# Everything except the ledger amounts. Best-effort on the metadata tags (Tally
# names them inconsistently across versions); guaranteed on inventory + narration.
function Get-VoucherDetails($v) {
    $orders = Get-BuyerOrders $v
    # Dispatch/logistics fields sit in their own nested wrappers -- scope the lookup
    # to the wrapper so a generic tag name (e.g. BILLNUMBER) can't match elsewhere.
    #   e-way bill  : <EWAYBILLDETAILS.LIST><BILLNUMBER>..</><BILLDATE>..</></>
    #   delivery note: <INVOICEDELNOTES.LIST><BASICSHIPDELIVERYNOTE>..</><BASICSHIPPINGDATE>..</></>
    $eway    = $v.SelectSingleNode(".//EWAYBILLDETAILS.LIST")
    $ewayNo  = if ($eway) { xfirst $eway @("BILLNUMBER","EWAYBILLNUMBER","EWAYBILLNO") } else { "" }
    $deln    = $v.SelectSingleNode(".//INVOICEDELNOTES.LIST")
    $delNote = if ($deln) { xfirst $deln @("BASICSHIPDELIVERYNOTE","DELIVERYNOTENO") } else { "" }
    $delDate = if ($deln) { xfirst $deln @("BASICSHIPPINGDATE","BASICSHIPDELIVERYNOTEDATE") } else { "" }
    # Party (supplier on a purchase / customer on a sale) mailing address = ADDRESS.LIST,
    # with the party's pincode (a separate PARTYPINCODE tag) appended as a line.
    $partyAddr = @(xaddress $v @("ADDRESS.LIST","LEDGERMAILINGADDRESS.LIST","BASICBUYERADDRESS.LIST"))
    $partyPin  = xfirst $v @("PARTYPINCODE")
    if ($partyPin -and (($partyAddr -join " ") -notmatch "Pincode")) { $partyAddr = @($partyAddr) + ("Pincode : " + $partyPin) }
    return [ordered]@{
        narration      = xfirst $v @("NARRATION")
        reference      = xfirst $v @("REFERENCE","BASICORDERREF")
        refDate        = xfirst $v @("REFERENCEDATE")
        # party / buyer  (contact person/email/mobile are NOT on the voucher -- they
        # come from the party's Ledger master and are merged in by the API.)
        partyGstin     = xfirst $v @("PARTYGSTIN","CONSIGNEEGSTIN")
        partyName      = xfirst $v @("PARTYNAME","PARTYLEDGERNAME","PARTYMAILINGNAME","BASICBUYERNAME")
        partyMailName  = xfirst $v @("PARTYMAILINGNAME","BASICBUYERNAME")
        # The party's OWN mailing address is ADDRESS.LIST (+ PARTYPINCODE). On a sale
        # that equals the buyer address; on a PURCHASE it's the supplier's (whereas
        # BASICBUYERADDRESS is CDC-the-buyer's) -- so ADDRESS.LIST must come first or the
        # supplier block gets CDC's address. See $partyAddr built above.
        partyAddress   = $partyAddr
        partyState     = xfirst $v @("PARTYSTATENAME","STATENAME","CONSIGNEESTATENAME")
        placeOfSupply  = xfirst $v @("PLACEOFSUPPLY")
        # consignee (ship-to)
        consigneeName  = xfirst $v @("CONSIGNEEMAILINGNAME","BASICBUYERNAME")
        consigneeGstin = xfirst $v @("CONSIGNEEGSTIN","PARTYGSTIN")
        consigneeAddr  = xaddress $v @("ADDRESS.LIST","CONSIGNEEADDRESS.LIST")
        consigneeState = xfirst $v @("CONSIGNEESTATENAME","STATENAME")
        # dispatch / logistics
        deliveryNote     = $delNote
        deliveryNoteDate = $delDate
        despatchDocNo    = xfirst $v @("BASICSHIPDOCUMENTNO")
        despatchedThrough= xfirst $v @("BASICSHIPPEDBY")
        destination      = xfirst $v @("BASICFINALDESTINATION","DESTINATION")
        billOfLading     = xfirst $v @("BILLOFLADINGNO")
        billOfLadingDate = xfirst $v @("BILLOFLADINGDATE")
        ewayBillNo       = $ewayNo
        vehicleNo        = xfirst $v @("BASICSHIPVESSELNO","VEHICLENUMBER","MOTORVEHICLENO")
        termsOfPayment   = xfirst $v @("BASICDUEDATEOFPYMT","TERMSOFPAYMENT")
        termsOfDelivery  = xfirst $v @("BASICORDERTERMS","TERMSOFDELIVERY")
        buyersOrderNo    = $orders.no
        buyersOrderDate  = $orders.date
        # e-invoice
        irn      = xfirst $v @("IRN","IRNNUM")
        ackNo    = xfirst $v @("ACKNO","IRNACKNO")
        ackDate  = xfirst $v @("ACKDATE","IRNACKDATE")
        # line items
        items    = Get-InventoryItems $v
    }
}
# Turn one XML <VOUCHER> node into the dashboard-shaped object (reads $isPartyLedger
# at call time). Returns $null for a dateless node.
function ConvertTo-VoucherObject($v) {
    $date = xval $v.DATE; if (-not $date) { return $null }
    $vtype = xval $v.VOUCHERTYPENAME
    $vnum  = xval $v.VOUCHERNUMBER
    $party = xval $v.PARTYLEDGERNAME
    if (-not $party) { $party = xval $v.PARTYNAME }
    $guid  = xval $v.GUID
    if (-not $guid) { $guid = xval $v.MASTERID }
    if (-not $guid) { $guid = xval $v.VOUCHERKEY }
    if (-not $guid) { $guid = xval $v.ALTERID }
    $postings = New-Object System.Collections.ArrayList
    Collect-Postings $v $postings
    $ledObj = [ordered]@{}; $partyObj = [ordered]@{}
    foreach ($p in $postings) {
        $ln = $p.Ledger; $amt = $p.Amount
        if ($isPartyLedger[$ln]) {
            if ($partyObj.Contains($ln)) { $partyObj[$ln] = [math]::Round($partyObj[$ln] + $amt, 2) } else { $partyObj[$ln] = $amt }
        } else {
            if ($ledObj.Contains($ln)) { $ledObj[$ln] = [math]::Round($ledObj[$ln] + $amt, 2) } else { $ledObj[$ln] = $amt }
        }
    }
    $details = Get-VoucherDetails $v
    $billAllocs = New-Object System.Collections.ArrayList
    Collect-BillAllocs $v $billAllocs
    $out = [ordered]@{ date=$date; party=$party; no=$vnum; type=$vtype; ledgers=$ledObj; party_ledgers=$partyObj; details=$details; guid=$guid }
    if ($billAllocs.Count -gt 0) { $out.bills = $billAllocs.ToArray() }
    # A cancelled voucher is not a transaction, and an OPTIONAL one is a draft Tally
    # itself leaves out of every report -- but it reaches the Day Book looking exactly
    # like a real sale, so counting it would quietly inflate revenue. Carried as flags
    # rather than dropped here: a voucher CANCELLED after we stored it must be able to
    # arrive and turn its stored copy off, which a payload that omits it cannot do.
    # Only set when true, so nothing is added to the 99.9% of vouchers that are real.
    if (IsYes (xfirst $v @("ISCANCELLED"))) { $out.cancelled = $true }
    if (IsYes (xfirst $v @("ISOPTIONAL")))  { $out.optional  = $true }
    return $out
}
# Pull one day's Day Book, return an ArrayList of voucher objects.
function Get-DayVouchers([string]$ymd) {
    $payload = @"
<ENVELOPE>
  <HEADER><TALLYREQUEST>Export Data</TALLYREQUEST></HEADER>
  <BODY><EXPORTDATA><REQUESTDESC>
    <REPORTNAME>Day Book</REPORTNAME>
    <STATICVARIABLES>
      <SVCURRENTCOMPANY>$Company</SVCURRENTCOMPANY>
      <SVCURRENTDATE>$ymd</SVCURRENTDATE>
      <SVFROMDATE>$ymd</SVFROMDATE>
      <SVTODATE>$ymd</SVTODATE>
      <SVEXPORTFORMAT>`$`$SysName:XML</SVEXPORTFORMAT>
    </STATICVARIABLES>
  </REQUESTDESC></EXPORTDATA></BODY>
</ENVELOPE>
"@
    $out = New-Object System.Collections.ArrayList
    try { $raw = Post-Tally $payload } catch {
        Write-Warning ("  {0} : request failed - {1}" -f $ymd, $_.Exception.Message)
        [void]$script:FailedDays.Add($ymd)
        return $out
    }
    [xml]$xml = $raw
    foreach ($v in $xml.SelectNodes("//VOUCHER")) { $o = ConvertTo-VoucherObject $v; if ($o) { [void]$out.Add($o) } }
    return $out
}
# Lightweight metadata scan: every voucher's guid + date + alterId over a range.
# One request, a few fields - the basis for ALTERID incremental sync.
function Get-VoucherMeta([string]$fromYmd, [string]$toYmd) {
    $payload = @"
<ENVELOPE>
  <HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST><TYPE>Collection</TYPE><ID>VchMeta</ID></HEADER>
  <BODY><DESC>
    <STATICVARIABLES>
      <SVCURRENTCOMPANY>$Company</SVCURRENTCOMPANY>
      <SVFROMDATE>$fromYmd</SVFROMDATE>
      <SVTODATE>$toYmd</SVTODATE>
      <SVEXPORTFORMAT>`$`$SysName:XML</SVEXPORTFORMAT>
    </STATICVARIABLES>
    <TDL><TDLMESSAGE>
      <COLLECTION NAME="VchMeta" ISMODIFY="No">
        <TYPE>Voucher</TYPE>
        <FETCH>GUID, MASTERID, DATE, ALTERID</FETCH>
      </COLLECTION>
    </TDLMESSAGE></TDL>
  </DESC></BODY>
</ENVELOPE>
"@
    $out = New-Object System.Collections.ArrayList
    [xml]$xml = Post-Tally $payload
    foreach ($v in $xml.SelectNodes("//VOUCHER")) {
        $g = xval $v.GUID; if (-not $g) { $g = xval $v.MASTERID }
        $dt = xval $v.DATE
        if ($dt -and $dt.Length -ne 8) { try { $dt = ([datetime]$dt).ToString('yyyyMMdd') } catch {} }
        $al = 0; [int]::TryParse((xval $v.ALTERID), [ref]$al) | Out-Null
        if ($g -and $dt) { [void]$out.Add([PSCustomObject]@{ guid=$g; date=$dt; alterId=$al }) }
    }
    return $out
}
# Full incremental cycle: ask the API how far we've synced, scan metadata, pull
# only changed dates in full, post back (replace-by-date + deletion reconcile).
function Invoke-Incremental {
    if (-not $IngestUrl) { throw "Incremental needs -IngestUrl. Offline: use a full pull + loader.js --reset." }
    $base = $IngestUrl.TrimEnd('/')
    $lastAlter = 0
    $markCo = ""
    try {
        $st = Invoke-WebRequest -Uri ("{0}/api/sync-state?branch={1}" -f $base, $Branch) -UseBasicParsing
        $stObj = ($st.Content) | ConvertFrom-Json
        $lastAlter = [int]($stObj.lastAlterId)
        if ($stObj.company) { $markCo = "$($stObj.company)".Trim() }
    } catch { Write-Warning ("  sync-state fetch failed, assuming 0: {0}" -f $_.Exception.Message) }
    Write-Host ("Incremental sync (branch {0}) - lastAlterId={1}" -f $Branch, $lastAlter)

    # THE YEARLY SPLIT. ALTERID is a per-COMPANY counter, and the mark above was left by
    # whichever company was synced last. Against a different company it means nothing:
    # the new year's counter starts again, so every change numbered below the old mark
    # would never be seen. So when the company has changed, start from 0. Every date in
    # the window is then re-read and REPLACED on the server, which is also what keeps the
    # year from doubling if the split gave its vouchers new ids.
    if ($markCo -and $markCo -ne $Company.Trim()) {
        $fyMark = -1; $fyMine = -1
        if ($markCo  -match '(\d{4})-(\d{2})\s*$') { $fyMark = [int]$Matches[1] }
        if ($Company -match '(\d{4})-(\d{2})\s*$') { $fyMine = [int]$Matches[1] }
        # Never BACKWARDS. If the newer company is simply not open, falling back to last
        # year's would re-read a closed year for hours and move the mark onto it, and the
        # next run would do the same in the other direction.
        if ($fyMark -ge 0 -and $fyMine -ge 0 -and $fyMine -lt $fyMark) {
            throw ("This branch is already synced from '{0}', a LATER year than '{1}'. Open '{0}' in Tally and sync that; an old year is pulled with run_backfill.ps1, never with -Incremental." -f $markCo, $Company)
        }
        Write-Host ("  COMPANY CHANGED: last synced from '{0}', now reading '{1}'." -f $markCo, $Company)
        Write-Host  "  Its change counter is its own, so the old mark is dropped and every day of the"
        Write-Host ("  window {0}..{1} is re-read once. Expect this run to take much longer than usual." -f $FromDate, $ToDate)
        $lastAlter = 0
    }

    $meta = Get-VoucherMeta $FromDate $ToDate
    Write-Host ("  metadata scan: {0} vouchers" -f $meta.Count)
    $changed = @{}; $currentGuids = New-Object System.Collections.ArrayList; $maxAlter = $lastAlter
    $scanFrom = $null; $scanTo = $null
    foreach ($m in $meta) {
        [void]$currentGuids.Add($m.guid)
        if ($m.alterId -gt $maxAlter) { $maxAlter = $m.alterId }
        if ($m.alterId -gt $lastAlter) { $changed[$m.date] = $true }
        if ($null -eq $scanFrom -or $m.date -lt $scanFrom) { $scanFrom = $m.date }
        if ($null -eq $scanTo   -or $m.date -gt $scanTo)   { $scanTo   = $m.date }
    }
    $changedDates = @($changed.Keys | Sort-Object)
    Write-Host ("  changed dates: {0}  newMaxAlterId: {1}" -f $changedDates.Count, $maxAlter)
    if ($DryRun) { Write-Host ("  [DryRun] would re-pull: {0}" -f ($changedDates -join ', ')); return }

    $vouchers = New-Object System.Collections.ArrayList
    foreach ($cd in $changedDates) {
        $dv = Get-DayVouchers $cd
        foreach ($o in $dv) { [void]$vouchers.Add($o) }
        Write-Host ("    {0}: {1} vouchers" -f $cd, $dv.Count)
        Start-Sleep -Milliseconds 150
    }
    $payload = [ordered]@{
        branch       = $Branch
        company      = $Company
        lastAlterId  = $maxAlter
        changedDates = $changedDates
        vouchers     = $vouchers.ToArray()
        master       = $masterObj
        currentGuids = $currentGuids.ToArray()
        scanFrom     = $scanFrom
        scanTo       = $scanTo
        reconcile    = $true
    }
    $body = $payload | ConvertTo-Json -Depth 12 -Compress
    $headers = @{ 'Content-Type' = 'application/json' }
    if ($IngestToken) { $headers['x-ingest-token'] = $IngestToken }
    $resp = Invoke-WebRequest -Uri ("{0}/sync" -f $base) -Method Post -Body $body -Headers $headers -UseBasicParsing
    Write-Host ("  sync posted: {0}" -f $resp.Content)
}

# ---- TARGETED re-sync of specific voucher numbers -------------------------
# Server-side Collection filter finds a voucher's DATE by its exact number, so we
# can re-pull just that one day's full detail and upsert only the wanted vouchers.
function Find-VoucherDate([string]$vno) {
    # CONTAINS (not '=') is far more tolerant of how Tally stores the number, then we
    # confirm the exact match in PS (xval trims, so trailing-space numbers still match).
    $q = @"
<ENVELOPE><HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST><TYPE>Collection</TYPE><ID>VFind</ID></HEADER>
<BODY><DESC><STATICVARIABLES>
<SVCURRENTCOMPANY>$Company</SVCURRENTCOMPANY>
<SVFROMDATE>20250401</SVFROMDATE><SVTODATE>20270331</SVTODATE>
<SVEXPORTFORMAT>`$`$SysName:XML</SVEXPORTFORMAT>
</STATICVARIABLES>
<TDL><TDLMESSAGE>
<COLLECTION NAME="VFind" ISMODIFY="No"><TYPE>Voucher</TYPE><FILTER>fNo</FILTER></COLLECTION>
<SYSTEM TYPE="Formulae" NAME="fNo">`$VoucherNumber CONTAINS "$vno"</SYSTEM>
</TDLMESSAGE></TDL></DESC></BODY></ENVELOPE>
"@
    [xml]$xml = Post-Tally $q
    $fallback = ""
    foreach ($n in $xml.SelectNodes("//VOUCHER")) {
        $dt = xval $n.DATE
        if ($dt -and $dt.Length -ne 8) { try { $dt = ([datetime]$dt).ToString('yyyyMMdd') } catch {} }
        if (-not $dt) { continue }
        if ((xval $n.VOUCHERNUMBER) -eq $vno) { return $dt }   # exact
        if (-not $fallback) { $fallback = $dt }                 # first CONTAINS hit
    }
    return $fallback
}
function Invoke-Targeted {
    $nos = @($VoucherNos -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    Write-Host ("Targeted re-sync (branch {0}): {1}" -f $Branch, ($nos -join ', '))
    $want = @{}; foreach ($n in $nos) { $want[$n] = $true }
    $days = @{}
    foreach ($vno in $nos) {
        $d = Find-VoucherDate $vno
        if ($d) { $days[$d] = $true; Write-Host ("  {0} -> {1}" -f $vno, $d) }
        else    { Write-Warning ("  {0}: not found in {1}" -f $vno, $Company) }
    }
    $out = New-Object System.Collections.ArrayList
    foreach ($ymd in ($days.Keys | Sort-Object)) {
        foreach ($o in (Get-DayVouchers $ymd)) {
            if ($want[$o.no]) {
                $ni = 0; if ($o.details -and $o.details.items) { $ni = @($o.details.items).Count }
                $nl = 0; if ($o.ledgers) { $nl = @($o.ledgers.Keys).Count }
                Write-Host ("    + {0}  (type='{1}', items={2}, ledgers={3})" -f $o.no, $o.type, $ni, $nl)
                [void]$out.Add($o)
            }
        }
    }
    Write-Host ("  collected {0} voucher(s)" -f $out.Count)
    if ($out.Count -eq 0) { Write-Warning "nothing matched - check the exact voucher numbers/company."; return }
    if (-not $IngestUrl) {
        $p = Join-Path $OutDir ("{0}_TargetVouchers.json" -f $Branch)
        [System.IO.File]::WriteAllText($p, ($out.ToArray() | ConvertTo-Json -Depth 12 -Compress), (New-Object System.Text.UTF8Encoding($false)))
        Write-Host ("  no -IngestUrl: wrote {0} (push it yourself)." -f $p); return
    }
    # Upsert ONLY these vouchers (+ master, so the contact block enriches).
    $payload = [ordered]@{ branch = $Branch; master = $masterObj; vouchers = $out.ToArray() }
    $body = $payload | ConvertTo-Json -Depth 12 -Compress
    $headers = @{ 'Content-Type' = 'application/json' }
    if ($IngestToken) { $headers['x-ingest-token'] = $IngestToken }
    $resp = Invoke-WebRequest -Uri ("{0}/ingest" -f $IngestUrl.TrimEnd('/')) -Method Post -Body $body -Headers $headers -UseBasicParsing
    Write-Host ("  ingest OK: {0}" -f $resp.Content)
}

# ======================================================================
# COMPANY DISCOVERY - which years does this Tally actually hold?
# ======================================================================
# A multi-year back-fill needs the EXACT company name for each financial year
# (CDC keeps one company per FY). Guessing them is how a back-fill silently pulls
# nothing, so ask Tally. Run this first, then feed the names to run_backfill.ps1.
# A COMPANY node carries NAME as BOTH an attribute and a child element, so the
# convenient $node.NAME returns the pair and stringifies to "<value> NAME".
# Read each field explicitly instead: attribute first, then child element.
function CompField($node, [string]$field) {
    $a = $node.GetAttribute($field)
    if ($a) { return ($a -replace "[\x00-\x1f]","").Trim() }
    $e = $node.SelectSingleNode($field)
    if ($e) { return xval $e }
    return ""
}
# Which companies is the Tally at -TallyUrl actually serving right now? Asked by
# -ListCompanies, and again when a pull comes back empty -- on a shared or RDP
# machine the port can belong to a DIFFERENT Tally instance (another user's
# session), and then "company not loaded" is true but points at the wrong thing.
# Naming the companies that Tally DOES have open makes that obvious immediately.
function Get-OpenCompanyRows([int]$Attempts = 5, [int]$TimeoutSec = 180) {
    $companyPayload = @"
<ENVELOPE>
  <HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST>
  <TYPE>Collection</TYPE><ID>CompanyList</ID></HEADER>
  <BODY><DESC>
    <STATICVARIABLES>
      <SVEXPORTFORMAT>`$`$SysName:XML</SVEXPORTFORMAT>
    </STATICVARIABLES>
    <TDL><TDLMESSAGE>
      <COLLECTION NAME="CompanyList" ISMODIFY="No">
        <TYPE>Company</TYPE>
        <FETCH>NAME,STARTINGFROM,ENDINGAT,BOOKSFROM</FETCH>
      </COLLECTION>
    </TDLMESSAGE></TDL>
  </DESC></BODY>
</ENVELOPE>
"@
    $rawXml = Post-Tally $companyPayload $Attempts $TimeoutSec
    $script:CompaniesRawPath = Join-Path $OutDir "companies_raw.xml"
    [System.IO.File]::WriteAllText($script:CompaniesRawPath, $rawXml, (New-Object System.Text.UTF8Encoding($false)))
    [xml]$cx = $rawXml
    $rows = @(); $seen = @{}
    foreach ($c in $cx.SelectNodes("//COMPANY")) {
        $nm = CompField $c "NAME"
        # Skip the collection's own echo node and any duplicate.
        if (-not $nm -or $nm -eq "COMPANY" -or $seen.ContainsKey($nm)) { continue }
        $seen[$nm] = $true
        $rows += [PSCustomObject]@{
            Company = $nm
            From    = CompField $c "STARTINGFROM"
            Books   = CompField $c "BOOKSFROM"
            To      = CompField $c "ENDINGAT"
        }
    }
    # Comma so a single company still comes back as an array, not a bare object.
    return ,$rows
}

if ($ListCompaniesJson) {
    # The same discovery, as data. run_daily uses it to find out which Tally is
    # serving which company, so it can pull each one from exactly one port -- and
    # a second implementation of this lookup, free to drift from the first, is
    # exactly what should not exist.
    $rows = @()
    # One attempt, short: a caller probing several ports must not spend fourteen
    # seconds of retries discovering that nothing is listening on one of them.
    try { $rows = Get-OpenCompanyRows 1 10 } catch { $rows = @() }
    Write-Output (ConvertTo-Json @($rows) -Compress -Depth 4)
    return
}
if ($ListCompanies) {
    $rows = Get-OpenCompanyRows
    $rawPath = $script:CompaniesRawPath
    if ($rows.Count -eq 0) {
        Write-Warning ("Tally returned no companies. Raw reply saved to {0} for inspection." -f $rawPath)
    } else {
        Write-Host ("Companies OPEN in Tally at {0}:" -f $TallyUrl)
        $rows | Sort-Object Company | Format-Table -AutoSize | Out-String | Write-Host
    }
    Write-Host "NOTE: this lists only the companies currently OPEN in Tally, not every company on disk."
    Write-Host "      A year missing here cannot be pulled - open it first (Alt+F3 > Select Company), then re-run."
    Write-Host "      If a company IS open on your screen but missing above, this port belongs to a DIFFERENT"
    Write-Host "      Tally (on a shared/RDP box, whichever instance grabbed it first - possibly another user's)."
    Write-Host "      Check: netstat -ano | findstr :9001   then   tasklist /FI ""PID eq <pid>"" /V"
    Write-Host ("      Raw reply: {0}" -f $rawPath)
    Write-Host ""
    Write-Host "Feed the ones you want into run_backfill.ps1 -Companies 'FY=Exact Company Name', e.g."
    Write-Host "  -Companies '2023-24=CDC PRINTERS 2023-24','2024-25=CDC PRINTERS 2024-25'"
    return
}

# ======================================================================
# STEP 1 - MASTERS (ledgers + groups)
# ======================================================================
Write-Host "Pulling masters..."

$ledgerPayload = @"
<ENVELOPE>
  <HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST>
  <TYPE>Collection</TYPE><ID>LedgerList</ID></HEADER>
  <BODY><DESC>
    <STATICVARIABLES>
      <SVCURRENTCOMPANY>$Company</SVCURRENTCOMPANY>
      <SVEXPORTFORMAT>`$`$SysName:XML</SVEXPORTFORMAT>
    </STATICVARIABLES>
    <TDL><TDLMESSAGE>
      <COLLECTION NAME="LedgerList" ISMODIFY="No">
        <TYPE>Ledger</TYPE>
        <!-- Names, groups and contacts only. Balances are asked for SEPARATELY below:
             adding them here makes Tally compute every ledger's balance before it
             answers at all, which on a real company runs past the timeout and reads
             as a hang -- and takes the whole sync down with it. -->
        <FETCH>NAME,PARENT,GUID,LEDGERCONTACT,LEDGERMOBILE,LEDGERPHONE,EMAIL,PARTYGSTIN,GSTREGISTRATIONTYPE</FETCH>
      </COLLECTION>
    </TDLMESSAGE></TDL>
  </DESC></BODY>
</ENVELOPE>
"@

$groupPayload = @"
<ENVELOPE>
  <HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST>
  <TYPE>Collection</TYPE><ID>GroupList</ID></HEADER>
  <BODY><DESC>
    <STATICVARIABLES>
      <SVCURRENTCOMPANY>$Company</SVCURRENTCOMPANY>
      <SVEXPORTFORMAT>`$`$SysName:XML</SVEXPORTFORMAT>
    </STATICVARIABLES>
    <TDL><TDLMESSAGE>
      <COLLECTION NAME="GroupList" ISMODIFY="No">
        <TYPE>Group</TYPE>
        <FETCH>NAME,PARENT</FETCH>
      </COLLECTION>
    </TDLMESSAGE></TDL>
  </DESC></BODY>
</ENVELOPE>
"@

$ledgerToGroup = @{}   # ledger name -> immediate group
$groupToParent = @{}   # group name  -> parent group (or "" at root)
$ledgerContacts = @{}  # ledger name -> @{ name; email; mobile }  (party contact block)
$ledgerIds = @{}       # ledger name -> stable Tally GUID (survives renames)

[xml]$lx = Post-Tally $ledgerPayload
foreach ($l in $lx.SelectNodes("//LEDGER")) {
    $name = xval $l.NAME; if (-not $name) { continue }
    $ledgerToGroup[$name] = xval $l.PARENT
    # Stable ledger identity: GUID (falls back to MASTERID). Lets the dashboard merge
    # a party across a name change (Tally keeps the GUID when a ledger is renamed).
    $lguid = xval $l.GUID; if (-not $lguid) { $lguid = xval $l.MASTERID }
    if ($lguid) { $ledgerIds[$name] = $lguid }
    # Contact person / email / mobile live on the Ledger master, not on the voucher,
    # so the printable invoice's Bill-to contact block is sourced from here.
    $cName   = xval $l.LEDGERCONTACT
    $cEmail  = xval $l.EMAIL
    $cMobile = xval $l.LEDGERMOBILE; if (-not $cMobile) { $cMobile = xval $l.LEDGERPHONE }
    # GSTIN identifies the party far better than its name ever will, and it is the
    # one signal that survives a rename. Vouchers carry it too, but only for parties
    # that actually invoiced in the pulled range - taking it from the master covers
    # the rest (see server/aliasSuggest.js).
    $cGstin  = xval $l.PARTYGSTIN
    if ($cName -or $cEmail -or $cMobile -or $cGstin) {
        $ledgerContacts[$name] = [ordered]@{ name = $cName; email = $cEmail; mobile = $cMobile; gstin = $cGstin }
    }
}
Write-Host ("  Ledgers : {0}  (contacts: {1})" -f $ledgerToGroup.Count, $ledgerContacts.Count)

# ---- the rest of what Tally knows about a party -----------------------------
# PAN, the mailing address, state and country, and the landline as its own field.
# They are for the client list, not for any figure, so this is a SEPARATE request:
# a FETCH name this Tally does not recognise fails the request it is in, and asking
# for them alongside the ledger list would mean an unrecognised field took the whole
# daily sync down with it. Here the worst case is a client list with blank columns.
#
# Several names are asked for each thing because Tally moved them between releases,
# and xfirst takes whichever answered -- the same way the voucher fields are read.
$detailPayload = @"
<ENVELOPE>
  <HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST>
  <TYPE>Collection</TYPE><ID>LedgerDetail</ID></HEADER>
  <BODY><DESC>
    <STATICVARIABLES>
      <SVCURRENTCOMPANY>$Company</SVCURRENTCOMPANY>
      <SVEXPORTFORMAT>`$`$SysName:XML</SVEXPORTFORMAT>
    </STATICVARIABLES>
    <TDL><TDLMESSAGE>
      <COLLECTION NAME="LedgerDetail" ISMODIFY="No">
        <TYPE>Ledger</TYPE>
        <FETCH>NAME,INCOMETAXNUMBER,LEDGERPHONE,ADDRESS,LEDSTATENAME,COUNTRYNAME,PINCODE</FETCH>
      </COLLECTION>
    </TDLMESSAGE></TDL>
  </DESC></BODY>
</ENVELOPE>
"@
try {
    [xml]$dx = Post-Tally $detailPayload 1 60
    $extra = 0
    foreach ($l in $dx.SelectNodes("//LEDGER")) {
        $name = xval $l.NAME; if (-not $name) { continue }
        $pan     = xfirst $l @("INCOMETAXNUMBER")
        $phone   = xfirst $l @("LEDGERPHONE")
        $state   = xfirst $l @("LEDSTATENAME","PRIORSTATENAME","STATENAME")
        $country = xfirst $l @("COUNTRYNAME","LEDGERCOUNTRYNAME")
        $pin     = xfirst $l @("PINCODE")
        $addr    = (xaddress $l @("ADDRESS.LIST","LEDMAILINGADDRESS.LIST")) -join ", "
        if ($pin -and $addr) { $addr = $addr + " - " + $pin } elseif ($pin) { $addr = $pin }
        if (-not ($pan -or $phone -or $state -or $country -or $addr)) { continue }
        # These ADD to the contact block; they never clear what the ledger list found.
        $row = $ledgerContacts[$name]
        if (-not $row) { $row = [ordered]@{}; $ledgerContacts[$name] = $row }
        if ($pan)     { $row["pan"]     = $pan }
        if ($phone)   { $row["phone"]   = $phone }
        if ($state)   { $row["state"]   = $state }
        if ($country) { $row["country"] = $country }
        if ($addr)    { $row["address"] = $addr }
        $extra++
    }
    Write-Host ("  Party details: {0} ledgers carry a PAN, address, state or country" -f $extra)
} catch {
    Write-Warning ("  Party details (PAN/address/state/country) not fetched: {0}" -f $_.Exception.Message)
    Write-Warning "  The sync is unaffected -- only the client list's extra columns are."
}

[xml]$gx = Post-Tally $groupPayload
foreach ($g in $gx.SelectNodes("//GROUP")) {
    $name = xval $g.NAME; if (-not $name) { continue }
    $groupToParent[$name] = xval $g.PARENT
}
Write-Host ("  Groups  : {0}" -f $groupToParent.Count)

# ---- voucher types: which vouchers post to the books at all -----------------
# A Sales Order carries ledger amounts and posts nothing. Tally decides that by the
# RESERVED type a voucher type was created from, and a type can be named anything
# ("Purchase - Fixed Assets", "Journal - Export"), so the name on the voucher cannot say.
# This is the master that can: name -> parent, walked to its root by the server.
#
# Its own request, tried once, short: nothing about the voucher sync may wait on it, and
# without it the server falls back to judging by name and says that it did.
$vtypeToParent = @{}
$vtypePayload = @"
<ENVELOPE>
  <HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST>
  <TYPE>Collection</TYPE><ID>VchTypeList</ID></HEADER>
  <BODY><DESC>
    <STATICVARIABLES>
      <SVCURRENTCOMPANY>$Company</SVCURRENTCOMPANY>
      <SVEXPORTFORMAT>`$`$SysName:XML</SVEXPORTFORMAT>
    </STATICVARIABLES>
    <TDL><TDLMESSAGE>
      <COLLECTION NAME="VchTypeList" ISMODIFY="No">
        <TYPE>VoucherType</TYPE>
        <FETCH>NAME,PARENT</FETCH>
      </COLLECTION>
    </TDLMESSAGE></TDL>
  </DESC></BODY>
</ENVELOPE>
"@
try {
    [xml]$vx = Post-Tally $vtypePayload 1 60
    foreach ($t in $vx.SelectNodes("//VOUCHERTYPE")) {
        # NAME is both an attribute and a child here, as on COMPANY: read it explicitly.
        $vn = CompField $t "NAME"; if (-not $vn) { continue }
        $vp = ""
        $pe = $t.SelectSingleNode("PARENT"); if ($pe) { $vp = xval $pe }
        $vtypeToParent[$vn] = $vp
    }
    Write-Host ("  Voucher types: {0}" -f $vtypeToParent.Count)
} catch {
    Write-Warning ("  Voucher types not fetched: {0}" -f $_.Exception.Message)
    Write-Warning "  The sync is unaffected -- the trial balance will judge which vouchers post by their type NAMES, and say so."
}

# ---- what each party owed when the books opened -----------------------------
# CLOSINGBALANCE is not reachable this way and the attempt is abandoned: Tally has to
# walk every posting to work one out, and 886 ledgers that come back BY NAME in two
# seconds had not produced their balances in five minutes.
#
# OPENINGBALANCE is a different animal. It is a STORED field on the ledger master --
# typed in when the ledger was created, or carried in when the year was opened -- so
# it costs no more to read than the name does. And it is the missing half of the sum:
#
#     what a party owes today = its opening balance + every posting since
#
# The vouchers supply the postings. The opening supplies what was already owed before
# the oldest voucher we hold, which no amount of adding vouchers up can recover.
#
# WHAT DAY THE OPENING STANDS ON, WITHOUT ASKING TALLY TO COMPUTE ANYTHING.
#
#   1. Naming ANY date makes Tally recompute -- even the current period's own first day.
#      6,466 ledgers did not answer in two minutes, either time it was tried.
#   2. Two minutes of grinding leaves Tally too busy to answer what comes next, so the
#      attempt took the VOUCHER SYNC down with it. That is the worst outcome available.
#
# So the request names no date, which is instant, and the day is read off the company
# instead: BOOKSFROM, the day the books begin. Tally's own field, not a guess.
#
# It IS the books date, and this was measured the hard way. An earlier reading of a
# ledger in Tally seemed to show otherwise -- 66,23,663 against a stored 67,56,324 --
# and the difference was blamed on the current period. It was not: that report was
# sitting on a period box nobody had looked at. Asked properly, from 1-Apr-2025, Tally
# answers 67,56,324 for that ledger, to the rupee what OPENINGBALANCE gave. The two
# numbers then close exactly: opening + every posting since 1-Apr-2025 = the closing
# balance Tally prints today. Reading the whole screen before believing one line of it
# is the lesson; the period box is part of the answer.
#
# The timeout is short for the same reason as (2): this must never be able to wedge the
# sync again.
$ledgerOpening = @{}
$ledgerClosing = @{}
$openFrom = ""; $openTo = ""; $legacyBalancesOk = $false
# The date FIRST: an opening balance whose day is unknown cannot be added to anything,
# so if the company will not say when its books begin, we do not ask for openings at all.
$openingAsOn = ""
try {
    # THE ROW FOR THIS COMPANY, found by walking the list -- never by piping it.
    # Get-OpenCompanyRows returns `,$rows`, so a pipe receives the WHOLE list as one
    # object: Where-Object then passed all of it through whenever the name was anywhere in
    # it, `.Books` enumerated every company's date, and the `@()[0]` below quietly took the
    # FIRST OPEN COMPANY'S. With one company open that is the right one, which is why it
    # went unseen; with 2019-20 open beside it, the 2023-24 pull announced openings "as at
    # 20190401". A live sync run while an older year is open would have stored the live
    # opening under the older year's date -- and every balance built as opening + postings
    # since that day would then count a whole year twice.
    $openNow = Get-OpenCompanyRows
    $me = $null
    foreach ($coRow in $openNow) {
        if ("$(@($coRow.Company)[0])" -eq $Company) { $me = $coRow; break }
    }
    if ($me) {
        # Every field is unwrapped with @()[0]: Tally can answer one twice (attribute
        # and element both), and the array that makes travels all the way to Mongo,
        # where a date field compared against one matches no voucher at all.
        $bk = "$(@($me.Books)[0])".Trim()
        if ($bk -match '^\d{8}$') { $openingAsOn = $bk }
    }
} catch { }
if (-not $openingAsOn) {
    Write-Warning "  Openings: skipped -- Tally did not say when this company's books begin, and an opening balance without its day cannot be added to anything."
}
if ($openingAsOn -and $ledgerToGroup.Count -ge $MinLedgers) {
    # NAME THE PERIOD. Without SVFROMDATE/SVTODATE, OPENINGBALANCE is the opening of
    # whatever period the company happens to be sitting in -- and a company opened in
    # 2026-27 answers with the balance on 1-Apr-2026 while BOOKSFROM says 1-Apr-2025.
    # We stored the first and labelled it the second, so every balance computed as
    # "opening + postings since openingAsOn" counted a whole year twice.
    #
    # Proved against Tally's own Loans (Liability) group summary: six loan accounts came
    # out LOW BY EXACTLY their FY 2025-26 repayments, to the paisa, while a dormant
    # director loan was exactly right -- because a ledger with no postings cannot be
    # double-counted. Two PCFC accounts that Tally shows closed at nil read as 5.46 Cr
    # and 4.56 Cr in DEBIT for the same reason.
    #
    # So the period is pinned and the label is the date we actually asked for. Naming a
    # date does make Tally recompute, which is why this is still its own request with one
    # attempt and a short timeout -- the voucher sync must never wait on it.
    #
    # CLOSINGBALANCE comes back in the same request, as at the end of the window. That
    # is what makes the figures self-checking: opening + every posting we hold must equal
    # Tally's own closing, per ledger, with no export to reconcile against by hand.
    $openFrom = $openingAsOn
    $openTo   = $ToDate
    $openPayload = @"
<ENVELOPE>
  <HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST>
  <TYPE>Collection</TYPE><ID>LedgerOpening</ID></HEADER>
  <BODY><DESC>
    <STATICVARIABLES>
      <SVCURRENTCOMPANY>$Company</SVCURRENTCOMPANY>
      <SVFROMDATE TYPE="Date">$openFrom</SVFROMDATE>
      <SVTODATE TYPE="Date">$openTo</SVTODATE>
      <SVEXPORTFORMAT>`$`$SysName:XML</SVEXPORTFORMAT>
    </STATICVARIABLES>
    <TDL><TDLMESSAGE>
      <COLLECTION NAME="LedgerOpening" ISMODIFY="No">
        <TYPE>Ledger</TYPE>
        <FETCH>NAME,OPENINGBALANCE,CLOSINGBALANCE</FETCH>
      </COLLECTION>
    </TDLMESSAGE></TDL>
  </DESC></BODY>
</ENVELOPE>
"@
    # Its own request, tried ONCE with a short timeout. Undated it answers in about a
    # second, so anything slower means Tally is computing something we did not ask for,
    # and the right move is to give up at once rather than grind it into a state where
    # the voucher sync cannot get an answer either.
    try {
        [xml]$ox = Post-Tally $openPayload 1 60
        foreach ($l in $ox.SelectNodes("//LEDGER")) {
            $on = xval $l.NAME; if (-not $on) { continue }
            # Raw Tally sign, like every amount here: -ve = Dr, +ve = Cr. Only the
            # non-zero ones are kept -- most ledgers open square and would swell the
            # master document for nothing.
            $ob = ToAmount (xval $l.OPENINGBALANCE)
            if ($ob -ne 0) { $ledgerOpening[$on] = $ob }
            $cb = ToAmount (xval $l.CLOSINGBALANCE)
            if ($cb -ne 0) { $ledgerClosing[$on] = $cb }
        }
        $legacyBalancesOk = $true
        Write-Host ("  Openings: {0} ledgers carry one as at {1}, and {2} carry a closing as at {3} -- both asked for BY DATE, so neither can be the wrong period's" -f $ledgerOpening.Count, $openingAsOn, $ledgerClosing.Count, $openTo)
    } catch {
        Write-Warning ("  Ledger openings not fetched: {0}" -f $_.Exception.Message)
        Write-Warning "  The sync continues without them -- only outstanding-from-Tally is affected, no voucher data is lost."
    }
}

# ---- SAFETY: refuse to run if the company isn't really loaded -------------
# A live CDC company has thousands of ledgers. If Tally returns only a handful,
# the requested company is almost certainly NOT loaded in THIS Tally (wrong box,
# wrong company name, or company closed). Continuing would push a near-empty
# master and overwrite the good hierarchy in Mongo, breaking that branch's
# dashboard. Abort loudly instead. Override with -MinLedgers 0 if you really do
# have a tiny company.
if ($ledgerToGroup.Count -lt $MinLedgers) {
    Write-Warning ("Company '{0}' returned only {1} ledgers (< {2}). It is almost certainly NOT loaded in the Tally at {3} -- refusing to sync branch '{4}' so the good master/vouchers in Mongo are not overwritten with empty data. Load the correct company (or fix -Company / -Branch), or pass -MinLedgers 0 to override." -f $Company, $ledgerToGroup.Count, $MinLedgers, $TallyUrl, $Branch)
    # Name the companies that Tally DOES have open. If the one you asked for is
    # missing while it is plainly open on your screen, you are talking to someone
    # else's Tally: on a shared/RDP box the port belongs to whichever instance
    # grabbed it first, which can be another user's session entirely.
    try {
        $openRows = Get-OpenCompanyRows
        if ($openRows.Count -gt 0) {
            Write-Warning ("The Tally at {0} currently has these companies OPEN:" -f $TallyUrl)
            foreach ($r in $openRows) { Write-Warning ("    - {0}" -f $r.Company) }
            Write-Warning 'If the company you asked for is open on YOUR screen but is not in that list, that'
            Write-Warning 'is a different Tally instance. Find out whose it is with:'
            Write-Warning '    netstat -ano | findstr :<port>'
            Write-Warning '    tasklist /FI "PID eq <the pid it printed>" /V'
            Write-Warning 'then give your own Tally its own port (F1 > Settings > Connectivity) and pass'
            Write-Warning '-TallyUrl http://localhost:<your port> to this script and to run_daily/run_backfill.'
        } else {
            Write-Warning ("The Tally at {0} reports no open companies at all." -f $TallyUrl)
        }
    } catch {
        Write-Warning ("  (could not list that Tally's open companies: {0})" -f $_.Exception.Message)
    }
    exit 2
}

# ---- balance snapshots: one per financial year this pull covers -------------
# The block above keeps ONE opening and ONE closing, for the live company, because that is
# all the masters document can hold. A trial balance as on any date needs the opening of
# the PERIOD the date falls in -- and a revenue ledger starts every financial year at nil,
# so no adding-up of vouchers recovers an old year's opening. So each financial year this
# pull covers is asked for by name: opening as at its first day, closing as at its last
# (or as at -ToDate, for the year still running). The server keeps them per period, keyed
# branch|from, so an old year's pull writes its own slot and cannot touch another's.
#
# The closing is the half that proves the rest: opening + every voucher we hold for the
# period must equal it, ledger by ledger. Where it does, that year is completely captured.
#
#   -Incremental          only the year -ToDate falls in (one request a day, not several)
#   a full / historical   every year from -FromDate (or the day the books begin) to -ToDate
#   -VoucherNos, -DryRun  none
#
# Same discipline as the request above: its own request, ONE attempt, and the voucher sync
# never waits on it. A deliberate -Historical or -BalancesOnly run is given longer, since
# balances are the whole reason it is being run.
function Get-FyStartYear([string]$ymd) {
    $y = [int]$ymd.Substring(0, 4); $m = [int]$ymd.Substring(4, 2)
    if ($m -lt 4) { $y = $y - 1 }
    return $y
}
function Get-BalanceSnapshot([string]$from, [string]$to, [int]$timeoutSec) {
    $res = @{ ok = $false; opening = @{}; closing = @{} }
    $snapPayload = @"
<ENVELOPE>
  <HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST>
  <TYPE>Collection</TYPE><ID>LedgerBalances</ID></HEADER>
  <BODY><DESC>
    <STATICVARIABLES>
      <SVCURRENTCOMPANY>$Company</SVCURRENTCOMPANY>
      <SVFROMDATE TYPE="Date">$from</SVFROMDATE>
      <SVTODATE TYPE="Date">$to</SVTODATE>
      <SVEXPORTFORMAT>`$`$SysName:XML</SVEXPORTFORMAT>
    </STATICVARIABLES>
    <TDL><TDLMESSAGE>
      <COLLECTION NAME="LedgerBalances" ISMODIFY="No">
        <TYPE>Ledger</TYPE>
        <FETCH>NAME,OPENINGBALANCE,CLOSINGBALANCE</FETCH>
      </COLLECTION>
    </TDLMESSAGE></TDL>
  </DESC></BODY>
</ENVELOPE>
"@
    try {
        [xml]$sx = Post-Tally $snapPayload 1 $timeoutSec
        foreach ($l in $sx.SelectNodes("//LEDGER")) {
            $on = xval $l.NAME; if (-not $on) { continue }
            # Raw Tally sign: -ve = Dr, +ve = Cr. Nil balances are left out.
            $ob = ToAmount (xval $l.OPENINGBALANCE)
            if ($ob -ne 0) { $res.opening[$on] = $ob }
            $cb = ToAmount (xval $l.CLOSINGBALANCE)
            if ($cb -ne 0) { $res.closing[$on] = $cb }
        }
        $res.ok = $true
    } catch {
        Write-Warning ("  Balances {0}..{1} not fetched: {2}" -f $from, $to, $_.Exception.Message)
    }
    return $res
}
$snapshots = New-Object System.Collections.ArrayList
if (-not $VoucherNos -and -not $DryRun) {
    $snapLow = $FromDate
    if ($openingAsOn -and ([int]$openingAsOn -gt [int]$snapLow)) { $snapLow = $openingAsOn }
    if ($Incremental) { $snapLow = $ToDate }
    $snapTimeout = 60
    if ($Historical -or $BalancesOnly) { $snapTimeout = 300 }
    $fyFirst = Get-FyStartYear $snapLow
    $fyLast  = Get-FyStartYear $ToDate
    for ($fyY = $fyFirst; $fyY -le $fyLast; $fyY++) {
        $sFrom = "{0}0401" -f $fyY
        if ($openingAsOn -and ([int]$openingAsOn -gt [int]$sFrom)) { $sFrom = $openingAsOn }
        $sTo = "{0}0331" -f ($fyY + 1)
        if ([int]$ToDate -lt [int]$sTo) { $sTo = $ToDate }
        if ([int]$sTo -lt [int]$sFrom) { continue }
        $sOpen = $null; $sClose = $null
        if ($legacyBalancesOk -and $sFrom -eq $openFrom -and $sTo -eq $openTo) {
            # The request above asked for exactly this window: use its answer, do not ask twice.
            $sOpen = $ledgerOpening; $sClose = $ledgerClosing
        } else {
            $snap = Get-BalanceSnapshot $sFrom $sTo $snapTimeout
            if ($snap.ok) { $sOpen = $snap.opening; $sClose = $snap.closing }
        }
        if ($null -eq $sOpen) { continue }
        # A period with no balance at all is the shape of a failed answer, not of a company
        # with nothing in it. It is not sent, and the server would not store it if it were.
        if (($sOpen.Count + $sClose.Count) -eq 0) {
            Write-Warning ("  Balances {0}..{1}: Tally answered with none -- not sent." -f $sFrom, $sTo)
            continue
        }
        $oOpen = [ordered]@{}
        foreach ($ln in ($sOpen.Keys | Sort-Object)) { $oOpen[$ln] = $sOpen[$ln] }
        $oClose = [ordered]@{}
        foreach ($ln in ($sClose.Keys | Sort-Object)) { $oClose[$ln] = $sClose[$ln] }
        [void]$snapshots.Add([ordered]@{ from = $sFrom; to = $sTo; company = $Company; opening = $oOpen; closing = $oClose })
        Write-Host ("  Balances {0}..{1}: {2} ledgers open with one, {3} close with one" -f $sFrom, $sTo, $oOpen.Count, $oClose.Count)
    }
}

# ---- party classification -------------------------------------------------
# A ledger belongs in "party_ledgers" (vs "ledgers") when any group in its
# ancestry is a debtor / creditor / bank / cash / bank-OD / branch head.
# Verified to reproduce the reference amd_Transactions split at 99.977%.
$PARTY_ROOT_PATTERNS = @(
    'sundry debtors','sundry creditors','bank accounts',
    'cash-in-hand','cash in hand','bank od','bank occ',
    'branch / divisions','branch/divisions'
)
$groupIsPartyCache = @{}
function Test-PartyGroup([string]$grp) {
    if (-not $grp) { return $false }
    if ($groupIsPartyCache.ContainsKey($grp)) { return $groupIsPartyCache[$grp] }
    $cur = $grp; $seen = @{}; $result = $false
    while ($cur -and -not $seen.ContainsKey($cur)) {
        $seen[$cur] = $true
        $lc = $cur.ToLower()
        foreach ($p in $PARTY_ROOT_PATTERNS) { if ($lc -eq $p -or $lc.Contains($p)) { $result = $true; break } }
        if ($result) { break }
        $par = $groupToParent[$cur]
        if (-not $par -or $par -eq "Primary") { break }
        $cur = $par
    }
    $groupIsPartyCache[$grp] = $result
    return $result
}
# precompute per ledger
$isPartyLedger = @{}
foreach ($ln in $ledgerToGroup.Keys) { $isPartyLedger[$ln] = Test-PartyGroup $ledgerToGroup[$ln] }

# ---- build the Master JSON structure -------------------------------------
# groups: root heads (parent "" or "Primary") map to null, matching the dashboard hierarchy.
$mLedgers = [ordered]@{}
foreach ($ln in ($ledgerToGroup.Keys | Sort-Object)) { $mLedgers[$ln] = $ledgerToGroup[$ln] }
$mGroups = [ordered]@{}
foreach ($gn in ($groupToParent.Keys | Sort-Object)) {
    $par = $groupToParent[$gn]
    if (-not $par -or $par -eq "Primary") { $mGroups[$gn] = $null } else { $mGroups[$gn] = $par }
}
$mContacts = [ordered]@{}
foreach ($ln in ($ledgerContacts.Keys | Sort-Object)) { $mContacts[$ln] = $ledgerContacts[$ln] }
$mIds = [ordered]@{}
foreach ($ln in ($ledgerIds.Keys | Sort-Object)) { $mIds[$ln] = $ledgerIds[$ln] }
$mOpening = [ordered]@{}
foreach ($ln in ($ledgerOpening.Keys | Sort-Object)) { $mOpening[$ln] = $ledgerOpening[$ln] }
$mClosing = [ordered]@{}
foreach ($ln in ($ledgerClosing.Keys | Sort-Object)) { $mClosing[$ln] = $ledgerClosing[$ln] }
# The date is stored WITH the balances: a balance without the day it was struck on
# is not a fact anyone can use, and each company here covers one financial year.
$masterObj = [ordered]@{ ledgers = $mLedgers; groups = $mGroups; contacts = $mContacts; ids = $mIds;
                         opening = $mOpening; openingAsOn = $openingAsOn;
                         closing = $mClosing; closingAsOn = $ToDate;
                         openingAsOnDerived = $false }
# Voucher types and the per-year balance snapshots ride INSIDE the master, so they travel
# wherever it does -- /ingest, /sync, a targeted push, or a file loader.js pushes later --
# with no second transport to keep in step.
$mVtypes = [ordered]@{}
foreach ($vn in ($vtypeToParent.Keys | Sort-Object)) { $mVtypes[$vn] = $vtypeToParent[$vn] }
if ($mVtypes.Count -gt 0) { $masterObj.vtypes = $mVtypes }
$masterObj.snapshots = $snapshots.ToArray()

# ======================================================================
# BALANCES-ONLY MODE - masters, voucher types and balances; no vouchers.
# ======================================================================
# For a year whose vouchers are already in Mongo. Re-pulling them is a Tally request per
# day of the year; this is three or four requests in all.
if ($BalancesOnly) {
    if ($snapshots.Count -eq 0) {
        Write-Warning "Balances-only: Tally gave no balances for any period in the range, so there is nothing to store. Is the company idle at 'Gateway of Tally'? Nothing was pushed."
        exit 6
    }
    $balTag  = "{0}_{1}_to_{2}_balances" -f $Branch, $FromDate, $ToDate
    $balPath = Join-Path $OutDir ("{0}_Master.json" -f $balTag)
    [System.IO.File]::WriteAllText($balPath, ($masterObj | ConvertTo-Json -Depth 6 -Compress), (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("Wrote {0}" -f $balPath)
    if ($IngestUrl) {
        # No from/to on purpose: nothing about any voucher changed, so the server has no
        # year-on-year figures to rebuild on the strength of this push.
        $bPayload = [ordered]@{ branch = $Branch; vouchers = @(); master = $masterObj }
        if ($Historical) { $bPayload.masterMode = 'merge' }
        $bBody = $bPayload | ConvertTo-Json -Depth 12 -Compress
        $bHeaders = @{ 'Content-Type' = 'application/json' }
        if ($IngestToken) { $bHeaders['x-ingest-token'] = $IngestToken }
        try {
            $bResp = Invoke-WebRequest -Uri ("{0}/ingest" -f $IngestUrl.TrimEnd('/')) -Method Post -Body $bBody -Headers $bHeaders -UseBasicParsing
            Write-Host ("  Balances pushed: {0}" -f $bResp.Content)
        } catch {
            Write-Warning ("  Balances push FAILED: {0}" -f $_.Exception.Message)
            Write-Warning ("  The file is on disk at {0}; fix the URL/token and re-run." -f $balPath)
            exit 3
        }
    } else {
        Write-Host "No -IngestUrl given: balances written locally only."
    }
    Write-Host "Balances-only run complete."
    return
}

# ======================================================================
# INCREMENTAL MODE - short-circuits the full pull below.
# ======================================================================
if ($Incremental) {
    Invoke-Incremental
    Write-Host "Incremental run complete."
    return
}

# ======================================================================
# TARGETED MODE - re-sync only the named voucher(s), then stop.
# ======================================================================
if ($VoucherNos) {
    Invoke-Targeted
    Write-Host "Targeted run complete."
    return
}

# ======================================================================
# STEP 2 - DAY BOOK  ->  transactions in dashboard shape (full range)
# ======================================================================
Write-Host "Pulling day book..."

$txnsOut  = New-Object System.Collections.ArrayList
$csvDay   = New-Object System.Collections.ArrayList   # only used if -EmitCsv

$start = [datetime]::ParseExact($FromDate,'yyyyMMdd',$null)
$end   = [datetime]::ParseExact($ToDate,  'yyyyMMdd',$null)

for ($d = $start; $d -le $end; $d = $d.AddDays(1)) {
    $ymd = $d.ToString('yyyyMMdd')
    $dayV = Get-DayVouchers $ymd
    foreach ($o in $dayV) {
        [void]$txnsOut.Add($o)
        if ($EmitCsv) { [void]$csvDay.Add([PSCustomObject][ordered]@{ 'Date'=$o.date;'Vch Type'=$o.type;'Vch No.'=$o.no;'Party'=$o.party }) }
    }
    Write-Host ("  {0} : {1} vouchers" -f $ymd, $dayV.Count)
    Start-Sleep -Milliseconds 200
}

# One more try for any day the Day Book would not answer for. A failed day contributed
# nothing above, so a second answer cannot double anything.
if ($script:FailedDays.Count -gt 0) {
    $retryDays = @($script:FailedDays.ToArray() | Sort-Object -Unique)
    $script:FailedDays.Clear()
    Write-Warning ("  {0} day(s) did not answer -- trying each once more: {1}" -f $retryDays.Count, ($retryDays -join ', '))
    foreach ($ymd in $retryDays) {
        $dayV = Get-DayVouchers $ymd
        foreach ($o in $dayV) {
            [void]$txnsOut.Add($o)
            if ($EmitCsv) { [void]$csvDay.Add([PSCustomObject][ordered]@{ 'Date'=$o.date;'Vch Type'=$o.type;'Vch No.'=$o.no;'Party'=$o.party }) }
        }
        Write-Host ("  {0} : {1} vouchers (second attempt)" -f $ymd, $dayV.Count)
        Start-Sleep -Milliseconds 200
    }
}
# What STILL failed goes to the server with the period it belongs to, so a trial balance
# that does not reconcile can say which days to look at. Always sent by a pull that read
# vouchers -- an empty list is how an earlier failure gets cleared.
$masterObj.failedDays = @($script:FailedDays.ToArray() | Sort-Object -Unique)

Write-Host ""
Write-Host ("TOTAL vouchers: {0}" -f $txnsOut.Count)

# ======================================================================
# STEP 3 - WRITE JSON (dashboard-native)
# ======================================================================
# ConvertTo-Json needs a generous depth: master is 2 deep, txns are 3 deep.
# Empty {} buckets: force an object even when a voucher has no lines on a side.
function To-Json($obj, [int]$depth) {
    $j = $obj | ConvertTo-Json -Depth $depth -Compress
    return $j
}

# A historical pull is one of MANY (one per financial year), so its files are
# stamped with the range - otherwise each year's export would overwrite the last
# one, and the live daily export along with it.
$fileTag = if ($Historical) { "{0}_{1}_to_{2}" -f $Branch, $FromDate, $ToDate } else { $Branch }
$masterPath = Join-Path $OutDir ("{0}_Master.json"       -f $fileTag)
$txnsPath   = Join-Path $OutDir ("{0}_Transactions.json" -f $fileTag)

# Write master. ConvertTo-Json emits an empty ordered dict as {} correctly.
[System.IO.File]::WriteAllText($masterPath, (To-Json $masterObj 6), (New-Object System.Text.UTF8Encoding($false)))

# Transactions: build the array json. For 6k+ vouchers ConvertTo-Json is fine but
# guard the empty-bucket case (PS 5.1 renders an empty [ordered]@{} as {} - good).
# Depth 10: voucher -> details -> items[] -> item{} -> value needs the extra levels.
[System.IO.File]::WriteAllText($txnsPath, (To-Json $txnsOut.ToArray() 10), (New-Object System.Text.UTF8Encoding($false)))

Write-Host ("Wrote {0}" -f $masterPath)
Write-Host ("Wrote {0}" -f $txnsPath)

if ($EmitCsv -and $csvDay.Count -gt 0) {
    $stamp = if ($FromDate -eq $ToDate) { $FromDate } else { "${FromDate}_to_${ToDate}" }
    $csvDay | Export-Csv (Join-Path $OutDir "DayBook_$stamp.csv") -NoTypeInformation -Encoding UTF8
    Write-Host "Also wrote DayBook CSV."
}

# ======================================================================
# STEP 4 - OPTIONAL PUSH TO INGEST API
# ======================================================================
if ($IngestUrl) {
    Write-Host ("Pushing to {0}/ingest ..." -f $IngestUrl)
    # Chunked. A whole financial year is tens of thousands of vouchers and
    # serialises past the server's body limit, which comes back as 413 with
    # NOTHING stored. Ingest upserts on branch+guid, so the same data split over
    # several POSTs lands identically - and one bad chunk costs a chunk, not the
    # year. Master rides with the first chunk only.
    $all = $txnsOut.ToArray()
    $uri = "{0}/ingest" -f $IngestUrl.TrimEnd('/')
    $headers = @{ 'Content-Type' = 'application/json' }
    if ($IngestToken) { $headers['x-ingest-token'] = $IngestToken }
    # -Reset / -ResetAll: clear the branch BEFORE the first chunk, and only now that
    # the pull has succeeded and the files are on disk - so a Tally that answered
    # badly can never leave the branch empty. Nothing else deletes: the wrong
    # company's vouchers have their own GUIDs and no push overwrites them.
    if ($Reset -or $ResetAll) {
        $rUri = "{0}/admin/reset" -f $IngestUrl.TrimEnd('/')
        if ($ResetAll) { $rBody = [ordered]@{ branch = $Branch; all = $true } }
        else           { $rBody = [ordered]@{ branch = $Branch; from = $FromDate; to = $ToDate } }
        $scope = if ($ResetAll) { "ALL dates" } else { "{0}..{1}" -f $FromDate, $ToDate }
        Write-Host ("  Reset: clearing branch '{0}' ({1}) ..." -f $Branch, $scope)
        try {
            $rResp = Invoke-WebRequest -Uri $rUri -Method Post -Body ($rBody | ConvertTo-Json -Compress) -Headers $headers -UseBasicParsing
            Write-Host ("  Reset OK: {0}" -f $rResp.Content)
        } catch {
            Write-Warning ("  Reset FAILED: {0}" -f $_.Exception.Message)
            Write-Warning ("  Nothing will be pushed. Check {0}/api/meta before re-running: a request" -f $IngestUrl.TrimEnd('/'))
            Write-Warning "  that timed out may still have cleared the branch on the server."
            Write-Warning ("  Files are on disk at {0}; fix the URL/token and re-run." -f $OutDir)
            if ($Historical) { exit 3 }
            exit 4
        }
    }
    $total  = $all.Count
    $chunks = [int][Math]::Ceiling($total / [double]$ChunkSize)
    if ($chunks -lt 1) { $chunks = 1 }
    $sent   = 0
    $failed = $false
    for ($ci = 0; $ci -lt $chunks; $ci++) {
        $lo = $ci * $ChunkSize
        $hi = [Math]::Min($lo + $ChunkSize, $total) - 1
        # [object[]] so a one-voucher chunk still serialises as an array, not an object.
        [object[]]$slice = if ($hi -ge $lo) { @($all[$lo..$hi]) } else { @() }
        $payload = [ordered]@{
            branch  = $Branch
            from    = $FromDate
            to      = $ToDate
            vouchers= $slice
        }
        # Back-fill: this company's ledger master is the hierarchy as it stood in that
        # year. 'merge' keeps the live one intact and only files the ledgers Tally no
        # longer has, so these old vouchers still classify. See server/ingest.js.
        if ($ci -eq 0) {
            $payload.master = $masterObj
            if ($Historical) { $payload.masterMode = 'merge' }
        }
        $body = $payload | ConvertTo-Json -Depth 12 -Compress
        # Retry a chunk a few times before giving up. Over a run this long the far
        # end drops the occasional keep-alive connection ("A connection that was
        # expected to be kept alive was closed by the server"), and losing a whole
        # 34,000-voucher year to one dropped socket is absurd when the next attempt
        # succeeds. Upserts are idempotent, so a retry can only re-write the same
        # rows. A 4xx is NOT retried: a bad token or an oversized body fails the
        # same way however many times we ask.
        $attempt = 0; $maxAttempts = 4; $chunkOk = $false; $lastErr = ""
        while (-not $chunkOk -and $attempt -lt $maxAttempts) {
            $attempt++
            try {
                $resp = Invoke-WebRequest -Uri $uri -Method Post -Body $body -Headers $headers -UseBasicParsing
                $chunkOk = $true
            } catch {
                $lastErr = $_.Exception.Message
                $code = 0
                try { if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode } } catch { }
                if ($code -ge 400 -and $code -lt 500) { break }
                if ($attempt -lt $maxAttempts) {
                    $wait = [int][Math]::Pow(2, $attempt)   # 2s, 4s, 8s
                    Write-Warning ("  chunk {0}/{1} attempt {2}/{3} failed ({4}) - retrying in {5}s" -f ($ci + 1), $chunks, $attempt, $maxAttempts, $lastErr, $wait)
                    Start-Sleep -Seconds $wait
                }
            }
        }
        if ($chunkOk) {
            $sent += $slice.Count
            Write-Host ("  chunk {0}/{1}: {2}/{3} vouchers - {4}" -f ($ci + 1), $chunks, $sent, $total, $resp.Content)
        } else {
            Write-Warning ("  chunk {0}/{1} failed after {2} attempt(s): {3}" -f ($ci + 1), $chunks, $attempt, $lastErr)
            Write-Warning ("  {0}/{1} vouchers reached the server before this." -f $sent, $total)
            Write-Warning ("  The files are still on disk, so push them again WITHOUT re-pulling Tally:")
            # -historical matters: this is an old financial year, and without it that
            # year's ledger master would REPLACE the live hierarchy instead of merging.
            $histArg = ""
            if ($Historical) { $histArg = " --historical" }
            Write-Warning ("    node server\loader.js --dir {0} --branch {1} --url {2} --token <your-token> --chunk {3}{4}" -f $OutDir, $Branch, $IngestUrl.TrimEnd('/'), [Math]::Max(250, [int]($ChunkSize / 4)), $histArg)
            Write-Warning ("  (re-running this script also works, but re-pulls the whole range from Tally.)")
            $failed = $true
            break
        }
    }
    if (-not $failed) { Write-Host ("  Ingest OK: {0} vouchers in {1} chunk(s)." -f $sent, $chunks) }
    # A pull that never reached Mongo must not look like a success. It was already so
    # for a back-fill year -- run_backfill.ps1 would tick the year off and leave a silent
    # hole in the history -- and it is so for every pull now, because run_daily's weekly
    # sweep records the date it last swept and would record one that did not happen.
    # A caller that ignores the exit code is unaffected; one that trusts it can.
    if ($failed) { exit 3 }
} else {
    Write-Host "No -IngestUrl given: files written locally only."
    if ($Historical) {
        Write-Host ("Push them from an internet-connected machine with: node server/loader.js --dir <dir> --branch {0} --historical" -f $Branch)
        Write-Host ("  (--historical is REQUIRED for an old-year export, and loader.js expects the files named {0}_Master.json / {0}_Transactions.json - rename or pass one year at a time.)" -f $Branch)
    } else {
        Write-Host "Push them from an internet-connected machine with: node server/loader.js"
    }
}

# A day the Day Book never answered for is a hole in the books, however cleanly the rest
# arrived. Everything that WAS read has been written and pushed above; the exit code says
# the range is not whole, so run_backfill does not tick the year off and a caller that
# trusts the code is not told a lie.
if ($script:FailedDays.Count -gt 0) {
    $still = @($script:FailedDays.ToArray() | Sort-Object -Unique)
    Write-Warning ("{0} day(s) could NOT be read from Tally and are missing from this pull: {1}" -f $still.Count, ($still -join ', '))
    Write-Warning "Re-run just those days (-FromDate <day> -ToDate <day>) once Tally is idle at 'Gateway of Tally'."
    exit 5
}
