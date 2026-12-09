# economic-intelligence — FRED → S3 → Databricks

Personal macro / residential real estate dataset. FRED series are pulled by an AWS Lambda,
landed as raw JSON in S3, and loaded into Delta tables on Databricks Free Edition.
All AWS infrastructure is managed with Terraform.

## How to work with me (walkthrough mode)

I want to learn this stack, not just get it built. When we work in this repo:

- Work **one phase at a time** (see Build phases). Don't jump ahead or scaffold later phases early.
- At the start of a phase, say in 2–4 sentences what we're building and why, then the files we'll touch.
- Write code in small pieces (one resource group, one function) and explain anything non-obvious:
  IAM policies, trust relationships, Terraform lifecycle and dependency behavior, Spark/Delta semantics.
- **Never run `terraform apply`, `terraform destroy`, or anything that creates, changes or deletes cloud resources.**
  You may run `terraform fmt`, `terraform validate` and `terraform plan`, and walk me through the plan output.
  I run `apply` myself.
- Never put secrets in code, tfvars that are committed, or Terraform state. Flag it if a design would.
- End each phase at its **Checkpoint**: tell me exactly what to run to verify it, and wait for me to confirm
  before starting the next phase. Update the phase checklist at the bottom of this file when one is done.
- If something here conflicts with current AWS / Databricks / FRED docs, say so and check the docs.
  Don't silently pick one.
- Prefer boring, explicit code over clever abstractions. No Terraform modules until something is duplicated.

## Architecture

```
EventBridge Scheduler (daily)
        │
        ▼
Lambda fred_ingest (Python 3.12, stdlib only)
   ├── reads FRED API key from SSM Parameter Store (SecureString)
   ├── reads series list from config
   └── writes raw JSON ──► s3://economic-intelligence-raw-<account_id>/raw/fred/series_id=<ID>/ingest_date=<YYYY-MM-DD>/observations.json
                                         │
                       Unity Catalog storage credential (IAM role)
                       → external location → external volume
                                         │
                                         ▼
Databricks Free Edition (serverless)
   bronze.fred_observations_raw   ← COPY INTO (idempotent, file-level dedupe)
   silver.fred_observations       ← typed, deduped, one row per series/date/vintage
   gold.*                         ← residential + macro analysis tables
```

Why land files first instead of calling FRED from Databricks:
- Raw dated files keep FRED revisions (vintages), so history can be rebuilt or audited.
- Ingestion keeps working even if the Databricks side changes.
- Not a reason: outbound access. Free Edition serverless restricts outbound internet, but api.stlouisfed.org was
  reachable from this workspace (tested 2026-11, when ingestion ran in Databricks).

## Repo layout

```
.
├── CLAUDE.md
├── README.md
├── .gitignore                 # .terraform/, *.tfstate*, *.tfvars (except example), build/, .venv/
├── .github/workflows/ci.yml   # bundle validate on PRs; bundle deploy -t prod on push to main
├── databricks.yml             # Databricks bundle: dev + prod targets
├── resources/                 # bundle resources (setup.job.yml; pipeline job added in Phase 10)
├── config/
│   └── series.json            # FRED series IDs to ingest + notes on each
├── lambdas/
│   └── fred_ingest/
│       ├── handler.py
│       ├── fred_client.py
│       └── tests/
├── infra/
│   ├── bootstrap/             # one-time: remote state bucket (local state)
│   └── main/                  # everything else
│       ├── versions.tf        # terraform + provider version pins, S3 backend
│       ├── providers.tf
│       ├── variables.tf
│       ├── outputs.tf
│       ├── terraform.tfvars.example
│       ├── s3.tf
│       ├── secrets.tf
│       ├── lambda.tf
│       ├── scheduler.tf
│       ├── monitoring.tf
│       └── databricks_access.tf   # IAM role Unity Catalog assumes
└── databricks/
    ├── 00_setup_catalog.sql   # catalog + schemas, run by the setup job
    ├── 01_setup_volume.sql
    ├── 10_bronze_copy_into.sql
    ├── 20_silver.sql
    └── 30_gold/
```

## Conventions

**Terraform**
- Pin `required_version` and the `hashicorp/aws` provider with `~>`. Run `terraform fmt` before showing diffs.
- Remote state in S3 (bucket from `infra/bootstrap`) with lockfile-based locking (`use_lockfile = true`), not DynamoDB.
- `default_tags` in the provider: `project = "economic-intelligence"`, `managed_by = "terraform"`.
- Naming: `economic-intelligence-<thing>`. Buckets get the account ID suffix so they're globally unique:
  `economic-intelligence-raw-<account_id>` (data), `economic-intelligence-tfstate-<account_id>` (state).
- Least-privilege IAM: scope every policy to the specific bucket/prefix/secret ARN. No `*` resources unless the API requires it, with a comment explaining why.
- Use `aws_iam_policy_document` data sources, not inline JSON strings.

**Lambda**
- Python 3.12, **stdlib only** (`urllib.request`, `json`). Only `boto3` from the runtime. This keeps packaging to a plain `archive_file` zip.
- Config via env vars: `BUCKET`, `RAW_PREFIX`, `FRED_PARAM_NAME`, `SERIES_CONFIG` (JSON) or a bundled `series.json`.
- Event input can override the run: `{"series_ids": [...], "observation_start": "1990-01-01"}` for backfills.
- Log structured JSON lines (series_id, row count, s3 key, duration). Fail loudly: if any series fails, still write the
  others, then raise at the end so the run shows as an error.
- Retry FRED calls with exponential backoff on 429/5xx. Stay well under FRED's rate limit (sleep between series).
- Unit-test the pure logic (URL building, S3 key building, response parsing) with pytest and a stubbed HTTP response.
  No network in tests.

**S3 raw layout**
- `raw/fred/series_id=<ID>/ingest_date=<YYYY-MM-DD>/observations.json`. The file is the FRED response body plus an
  envelope: `{"series_id", "ingested_at", "request_params", "payload": <FRED response>}`.
- Also land series metadata (`/fred/series`) at `raw/fred_meta/series_id=<ID>/ingest_date=<…>/series.json`:
  units, frequency, seasonal adjustment, last_updated.
- Raw files are immutable: never overwrite or delete. Re-runs on the same day write the same key (overwrite is OK only for same-day reruns).

**FRED API**
- Base: `https://api.stlouisfed.org/fred/`. Endpoints: `series/observations`, `series`.
- Always pass `file_type=json` and `api_key`.
- Missing values come back as the string `"."`. Handle that in silver, not in the Lambda (raw stays raw).
- Vintages: `realtime_start` / `realtime_end` on each observation. Default pulls give the current vintage only.
  Decide in Phase 3 whether to also pull full vintage history (ALFRED-style `realtime_start=1776-07-04`) for key series.

**Databricks**
- SQL first; Python notebooks only where SQL can't do it.
- Everything is managed in the repo, nothing by hand in the UI. One catalog per environment (`var.catalog`):
  `economic_intelligence_dev` (dev target) and `economic_intelligence` (prod), each with schemas `bronze`, `silver`,
  `gold` (no dev prefix needed, the catalog already separates environments).
- Catalog and schemas are created by idempotent SQL (`databricks/00_setup_catalog.sql`, `CREATE ... IF NOT EXISTS`)
  run by the bundle's `setup` job on the Serverless Starter Warehouse (looked up by name), not by bundle
  `catalogs`/`schemas` resources: Free Edition's Default Storage makes the catalogs REST API reject catalogs without a
  storage location, while SQL `CREATE CATALOG` works. CI runs `bundle run setup -t prod` after every deploy; for dev,
  run `bundle deploy -t dev` then `bundle run setup -t dev`. Revisit bundle resources with `storage_root` after Phase 7.
- One-time bootstrap outside the bundle (like `infra/bootstrap`): the CI service principal needs `CREATE CATALOG`
  on the metastore, `CAN_USE` on the warehouse, and the `databricks-sql-access` workspace entitlement (needed for
  the warehouse lookup in `bundle validate` and for running SQL tasks).
- Workspace: `https://dbc-21474648-f078.cloud.databricks.com`, CLI profile `dbc-21474648-f078`.
- Bundle targets: `dev` (`mode: development`) prefixes names per user (`dev_anthony_bronze`,
  `[dev anthony] <job>`) and pauses schedules; I deploy it by hand to test. `prod` runs as the service principal
  `economic-intelligence-ci` and is deployed only by CI on push to main. Keep the dev target: it mirrors how
  enterprise teams use bundles. SQL must take catalog/schema as parameters, never hardcode them.
- `databricks bundle deploy` deletes anything removed from the bundle YAML. Run `databricks bundle plan -t <target>`
  first and read any deletes. Tables created by SQL aren't bundle-managed and are never dropped by a deploy.
- Bronze is append-only via `COPY INTO` (it skips files it already loaded). Keep `_metadata.file_path` as a column.
- Silver: explode observations, cast `date` and `value` (with `"."` → NULL), and keep `realtime_start` / `realtime_end` and
  `ingest_date`. Latest-vintage view on top.

## Build phases

### Phase 0 — Repo, tooling, state backend
- Tools: Terraform ≥ 1.10, AWS CLI v2 with a named profile, Python 3.12, pytest. Get a FRED API key.
- `infra/bootstrap`: S3 state bucket (versioning, encryption, public access block), local state.
- `infra/main/versions.tf`: S3 backend pointing at it.
- **Checkpoint:** `terraform init` succeeds in `infra/main`; state bucket visible in `aws s3 ls`.

### Phase 1 — Raw landing bucket
- `s3.tf`: dedicated bucket `economic-intelligence-raw-<account_id>`, fully managed by this repo: versioning, SSE-S3,
  public access block, ownership controls (BucketOwnerEnforced), `prevent_destroy`, lifecycle rule expiring
  noncurrent versions after 90 days (no storage-class transitions).
- `tony-databricks` is unrelated to this project; never reference or modify it.
- **Checkpoint:** `plan` shows only the expected resources; after my apply, `aws s3api get-bucket-versioning
  --bucket economic-intelligence-raw-<account_id>` shows Enabled.

### Phase 2 — FRED API key secret
- `secrets.tf`: `aws_ssm_parameter` (SecureString, Standard tier, AWS-managed `aws/ssm` key) named
  `/economic-intelligence/fred-api-key`, created with a placeholder value and `lifecycle { ignore_changes = [value] }`,
  so the real key never enters state.
- I set the value myself: `aws ssm put-parameter --name /economic-intelligence/fred-api-key --type SecureString
  --overwrite --value '<key>'`.
- **Checkpoint:** `aws ssm get-parameter --with-decryption` returns the key; `terraform state show` shows only the placeholder.

### Phase 3 — Lambda code (no infra yet)
- `fred_client.py`: fetch with retries; `handler.py`: loop series, build keys, `put_object`.
- `config/series.json`: start small (e.g. CSUSHPINSA, MORTGAGE30US, HOUST, PERMIT, CPIAUCSL, UNRATE, FEDFUNDS) and
  record why each is in.
- Tests for key building, envelope shape, `"."` passthrough, retry behavior.
- Decide on vintage strategy (see FRED API notes).
- **Checkpoint:** `pytest` passes; a local dry run with `--dry-run` prints the S3 keys it would write.

### Phase 4 — Lambda infra + schedule
- `lambda.tf`: `archive_file` zip, function (timeout sized for the series count, memory 256 MB), env vars,
  CloudWatch log group with retention set explicitly (create it in TF, before the function).
- IAM role: `s3:PutObject` on `raw/*` only, `ssm:GetParameter` on the one parameter, logs.
- `scheduler.tf`: `aws_scheduler_schedule` (EventBridge Scheduler) daily, with its own IAM role to invoke the function.
- `monitoring.tf`: CloudWatch alarm on Lambda `Errors` > 0 → SNS topic → my email.
- **Checkpoint:** `aws lambda invoke` with a one-series payload writes the expected object; logs show the structured line.

### Phase 5 — Backfill
- Invoke with `observation_start` far back for all series. Watch duration against timeout and FRED rate limits.
- **Checkpoint:** one object per series under today's `ingest_date`; spot-check row counts against fred.stlouisfed.org.

### Phase 6 — IAM role for Databricks Unity Catalog
- `databricks_access.tf`: role with read-only (`s3:GetObject`, `s3:ListBucket`, `s3:GetBucketLocation`) on the raw prefix.
- Trust policy: the Databricks Unity Catalog role **plus** the external ID. Take both values from the
  Databricks UI when creating the storage credential. Don't hardcode values from memory or blog posts.
  The role must also be able to assume itself (Databricks requirement), which is a two-pass apply:
  create the role, then add the self-trust. Explain why when we get there.
- **Checkpoint:** plan is clean; role ARN in outputs.

### Phase 7 — Databricks storage credential, external location, volume
- Create the storage credential (IAM role ARN from Phase 6) and external location in Catalog Explorer, then
  **Test connection**. Then `01_setup_volume.sql` creates an external volume over `raw/`.
- Free Edition risk: S3 access from serverless isn't guaranteed. Access-key based reads reportedly fail;
  the IAM-role/Unity Catalog route has worked for others. If Test connection or a read fails, stop and we pick a fallback:
  (a) LinkedIn-verify and keep this design, or (b) have the Lambda also push files into a Databricks managed volume via the Files API.
- Optional later: manage these with the `databricks/databricks` Terraform provider (workspace-level only;
  Free Edition has no account console/APIs).
- **Checkpoint:** `LIST '/Volumes/economic_intelligence/bronze/raw_fred/'` shows the files.

### Phase 8 — Bronze
- `10_bronze_copy_into.sql`: create table, `COPY INTO … FROM '/Volumes/…/raw/fred/' FILEFORMAT = JSON` with
  `_metadata.file_path` and parsed `series_id` / `ingest_date`.
- **Checkpoint:** re-running `COPY INTO` loads 0 new files; row counts match Phase 5.

### Phase 9 — Silver and gold
- Silver observations + series metadata dimension; latest-vintage view.
- Gold: start with one question about residential real estate (e.g. home prices vs mortgage rates vs starts) and build only what it needs.
- **Checkpoint:** spot-check a few values against the FRED site.

### Phase 10 — Databricks scheduling
- Databricks Job (within Free Edition job quotas) running bronze → silver → gold after the Lambda's schedule.
  Defined as a bundle resource in `resources/`, tested on the dev target, deployed to prod by CI.
- **Checkpoint:** one full unattended day: Lambda → files → job → updated gold tables.

## Progress

- [x] Phase 0 — Repo, tooling, state backend
- [x] Phase 1 — Raw landing bucket
- [x] Phase 2 — FRED API key secret
- [ ] Phase 3 — Lambda code
- [ ] Phase 4 — Lambda infra + schedule
- [ ] Phase 5 — Backfill
- [ ] Phase 6 — IAM role for Unity Catalog
- [ ] Phase 7 — Storage credential, external location, volume
- [ ] Phase 8 — Bronze
- [ ] Phase 9 — Silver and gold
- [ ] Phase 10 — Databricks scheduling

## Decisions log

Record decisions here as we make them (date, decision, why).

- 2026-12-09: Moved ingestion out of Databricks (wheel + `fred_ingestion` job removed) to Lambda → S3. Why: raw
  dated files keep vintages and ingestion doesn't depend on the Databricks side.
- 2026-12-09: Catalogs are bundle-managed, one per environment (`economic_intelligence_dev`, `economic_intelligence`);
  the hand-made catalog was dropped. Why: everything in the repo, as in an enterprise; separate catalogs keep dev
  deploys from touching prod data. Created by a SQL `setup` job, not bundle resources, because the catalogs API fails
  on Free Edition Default Storage ("Metastore storage root URL does not exist").
- 2026-12-09: Kept the bundle and CI (validate on PR, deploy prod on main), including the dev target. Why: practice
  for enterprise Databricks work.
- 2026-12-09: AWS naming `economic-intelligence-<thing>` and tag `project = "economic-intelligence"` (was
  `econ-data-*`). Why: one name across repo, Databricks and AWS; changed before anything was created.
- 2026-12-09: Raw data gets a dedicated, Terraform-managed bucket `economic-intelligence-raw-<account_id>`, not the
  shared `tony-databricks`. Why: bucket-level settings (versioning, lifecycle, policy) can be owned fully by this
  repo without affecting other work, `destroy` is clean, and no risk of overlapping Unity Catalog external locations.
  State keeps its own bucket from `infra/bootstrap`.
- 2026-12-09: AWS CLI profile `economic-intelligence` via `aws login` as IAM user `anthony-admin` (short-lived
  credentials, no per-command MFA); region us-east-1. Bootstrap and backend set `profile` explicitly.
- 2026-12-09: Raw bucket lifecycle expires noncurrent versions after 90 days, no IA/Glacier transition. Why:
  IA/Glacier IR bill a 128 KB minimum per object plus transition fees, more than Standard for small FRED JSON;
  90 days leaves time to recover a bad same-day rerun. Raw bucket has `prevent_destroy`: it's our raw history.
- 2026-12-09: FRED key in SSM Parameter Store (SecureString, Standard tier), not Secrets Manager. Why: free vs
  $0.40/secret/month, and rotation/cross-account features aren't needed. Terraform creates it with a placeholder and
  `ignore_changes = [value]`; the real key is set by CLI and never enters state.
