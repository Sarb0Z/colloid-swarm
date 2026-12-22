---
name: dynamic-security-scan
description: >
  Scans a running site or API for vulnerabilities with Nuclei and Katana, installed on the machine
  when a scan needs them: crawling, about 12,000 known-issue checks, active injection tests,
  signed-in scans, and comparison between accounts. Use for "dynamic security scan", "DAST",
  "vulnerability scan", "scan localhost", "scan staging", "nuclei", or an authorized assessment of
  a live target. It confirms scope first, proves the scan really ran, and reports findings with
  evidence and coverage gaps.
---

# Dynamic security scan

Use this skill for a running target, and `security-audit` or `pentesting` for source-only work.
Every Nuclei and Katana option stays available; the commands below are the usual run, not a limit.

## 1. Authorization

Before any request, state the scope in the conversation:

- The exact target address, and any other host the operator includes.
- The operator's authorization to test it now. Ask when it is missing; repository access, a hostname or a user role is not authorization.
- For a target other than loopback, what the run sends, so the operator can exclude a part: thousands of requests, 150 a second at most by default (`-rl`); some checks that POST, PUT or DELETE, a few tagged `intrusive` (`-etags intrusive` leaves those out); and callback tests that put the target's address in requests to ProjectDiscovery's public servers (`-ni` leaves them out, `-iserver` uses your own).
- Whether test accounts were supplied, and how many. Never repeat a credential.

## 2. Tools

```sh
command -v nuclei katana jq || brew install nuclei katana jq
nuclei -ut   # fetch or update the official checks
```

Without Homebrew, use a release binary from the `projectdiscovery/nuclei` and `projectdiscovery/katana` GitHub repositories, or `go install github.com/projectdiscovery/nuclei/v3/cmd/nuclei@latest` and `go install github.com/projectdiscovery/katana/cmd/katana@latest`. Their Docker images cannot reach a site on the host at `localhost`; use `host.docker.internal` there.

On a machine where the tools have not run before, prove them on `scripts/practice-site.py` first. Its opening comment lists what a working scan reports.

## 3. Prepare

```sh
skill=.agents/skills/dynamic-security-scan
target='https://staging.example.com'
run="$(mktemp -d)"; chmod 700 "$run"
```

- Write each account's headers to its own file, one `Name: value` a line, such as `$run/first.txt`, and pass the file to `-H`. A value typed on the command line shows in the process list. Leave `-H` out for an anonymous scan.
- Request one page only a signed-in user can read, with each header file (`curl -s -o /dev/null -w '%{http_code}' -H "@$run/first.txt" <address>`). Keep that address for step 7.

## 4. Crawl

```sh
katana -u "$target" -H "$run/first.txt" -fs fqdn -duf -jc -fx -jsonl -silent -o "$run/crawl.jsonl" </dev/null >/dev/null
jq -r '.request.endpoint' "$run/crawl.jsonl" | sort -u >"$run/urls.txt"
```

- `</dev/null` matters: without it Katana can wait forever for a target list on standard input.
- `-fs fqdn` keeps the crawl on the target's host. Katana's default takes in every host of the domain and sends them the session. Widen it with `-cs '<regex>'` for each host the operator included.
- `-duf` keeps pages with equal content. Without it Katana drops redirect links as duplicates.
- For an application that renders in the browser add `-hl -xhr`. For an API pass its specification to Nuclei instead: `-im openapi -l openapi.yaml`.
- `crawl.jsonl` holds the session in each request. Print from it only named fields, such as `.response.headers`, or `jq 'del(.request.raw, .request.headers)'`.
- Add to `urls.txt` the routes you know from the code that the crawl did not reach.

## 5. Scan

```sh
nuclei -u "$target" -H "$run/first.txt" -no-stdin -jsonl -or -stats -sj -o "$run/known.jsonl" 2>"$run/known.log"
nuclei -u "$target" -H "$run/first.txt" -t "$skill/templates" -no-stdin -jsonl -or -stats -sj -o "$run/extra.jsonl" 2>"$run/extra.log"
nuclei -l "$run/urls.txt" -H "$run/first.txt" -dast -no-stdin -jsonl -or -stats -sj -o "$run/active.jsonl" 2>"$run/active.log"
```

- The first command runs every default check and takes several minutes: start it in the background. For a quick pass add `-as` (checks for the detected stack) or `-tags exposure,misconfig`.
- The second runs this skill's own checks. The third attacks the parameters of each crawled address: injection, scripting, redirects, file inclusion, server-side requests.
- Reach further when the scope allows it: `-headless` for browser checks, `-code` for code templates, `-itags dos,fuzz,bruteforce` for the groups Nuclei leaves out by default.
- `-or` keeps requests and responses, and so the session, out of the results. `-no-stdin` stops Nuclei waiting minutes for a target list that a background shell never sends.

## 6. Compare accounts

The tools do not compare accounts. With two or more, request each address one account reached under the others and anonymously, and compare status and content:

```sh
while read -r url; do
  for who in first second; do
    printf '%s %s %s\n' "$who" "$(curl -s -o "$run/$who.body" -w '%{http_code} %{size_download}' -H "@$run/$who.txt" "$url")" "$url"
  done
  cmp -s "$run/first.body" "$run/second.body" && echo "  same content for both"
done <"$run/urls.txt"
```

Private content that a second account receives is a finding. Crawl as the higher role to list its addresses, then request them as the lower one.

## 7. Prove the scan ran

Nuclei exits 0 with an empty result when the target is down, so an empty file proves nothing. Before calling any part clean:

- Repeat the signed-in request from step 3. A changed status means the session ended during the scan: sign in again and rerun.
- Read the last `"requests"` line of each `.log`: `requests`, `errors` and `total`. Search the log for `unresponsive`: Nuclei stopped sending to that host. Fix the cause and rerun, or report the part as not covered.
- Check that `urls.txt` holds signed-in pages.

## 8. Judge

Read `references/attack-classes.md` for the classes that match what the crawl found. It covers what no tool decides alone: access control, tenant isolation, business logic, payments, webhooks. A finding cites scan evidence, names the address, and carries severity and confidence. Confirm a tool's match with one request of your own before reporting it as high or critical. Never infer a vulnerability from an untested route.

## 9. Report and clean up

1. **Scope:** target, accounts used by role, what the operator excluded.
2. **Coverage:** addresses crawled, requests and errors for each scan, and each class not tested with its reason.
3. **Findings:** highest severity first, with evidence, impact and remediation. Write `No verified findings` when evidence supports none.
4. **Next action:** the one fix or operator step that matters most.

Then delete `$run`: the crawl file holds the session. Keep a results file only when the operator asks for it.

A scan proves only the coverage it lists, never that the target is secure.
