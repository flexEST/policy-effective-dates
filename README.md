# Policy Effective Dates

Find dates where a territory has no active policy or more than one active policy.
The CLI works locally against a JSON export. It makes no requests, chooses no
winner when policies overlap, and can flag ambiguous calendars before they are
published or imported into another system.

## Quick start

Requires Perl 5.26+ with JSON::PP, Time::Local 1.27+, and Getopt::Long
modules. The test suite uses the bundled Test::More.

```sh
perl audit.pl --as-of 2027-03-11 examples/policies.json
prove -v tests/cli.t
```

The synthetic example reports two findings in `north`: an overlap
March 10–11 (revisions `v1` and `v2`) and a gap March 19–20. It reports
no coverage issues in `south`. The March 11 query names both conflicting
revisions instead of guessing which would govern.

## Use your own data

```json
{
  "from": "2027-03-01",
  "until": "2027-04-01",
  "territories": ["west"],
  "revisions": [
    {"territory":"west", "id":"old", "from":"2027-02-15", "until":"2027-03-15"},
    {"territory":"west", "id":"new", "from":"2027-03-15", "until":null}
  ]
}
```

- The top-level `from` / `until` define the audit horizon. The start is
  included, the end excluded. Revision ranges follow the same rule, so in
  this example March 15 belongs to `new` only. Dates are calendar days,
  must be YYYY-MM-DD, and support years 1900 through 9998.
- A revision with `until: null` is ongoing. Ranges are intersected with
  the horizon. A territory with no revisions has one full-horizon gap.
- Territory and revision identifiers must start with a letter and use up
  to 64 ASCII letters, digits, dots, underscores, or hyphens. Revision
  IDs are unique within a territory; the same ID may recur elsewhere.
- Use `--as-of YYYY-MM-DD` for one date within the horizon. The report
  shows that date's range, state and applicable revision IDs per territory.
  A gap lists none; an overlap lists all.
- Output is deterministic JSON, sorted by territory, time, and revision
  identifiers. The finding totals count ranges, not days. A change in
  the set of revisions starts a new range even if its state is unchanged.
- Input is limited to 2 MiB. The tool sweeps change dates instead of
  walking every calendar day. One input represents one policy family;
  audit unrelated policy families separately. The output checks date
  coverage only, not the terms or legal effect of a policy.

```sh
perl audit.pl --strict policies.json > report.json
```

Exit code **0** means a report was produced; with `--strict` it also means
every territory had unambiguous coverage. Code **1** means strict mode
found a gap or overlap. Code **2** means invalid input or usage, with a
diagnostic sent to stderr.

MIT licensed.
