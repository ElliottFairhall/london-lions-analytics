# London Lions Analytics - Architecture and design rationale

*Last updated: 2026-11-07 · commit 2edefc322*

## 1. Purpose and scope

A Snowflake data warehouse for a fictional football club, built around a "Single Player View": one row per player that
joins profile, match performance and market-value trend. The club and its brief are a made-up scenario used to practise
medallion layering, Kimball modelling, slowly changing dimensions and stored-procedure orchestration. The
[README](../README.md) covers deployment; the scenario is in `Brief/Club Profile.md`.

What it is not: a production system. The README badge says "Production-Ready", but nothing here has been run against
production data, the SQL has not been run against a Snowflake account as part of this document, and there is no
automated test suite (section 7). The source is the public Transfermarkt dataset published on Kaggle (CC0 licence,
recorded in `Test_Data/player-scores-metadata.json`), which is real third-party data rather than synthetic. Only the
club, its "Lions" squad label and the staff in the brief are invented.

## 2. How this project was built

This project was built with Claude Code (Anthropic's AI coding assistant) in a complementary role. Elliott Fairhall is
the author and owner: the project is debugged, tested and used by him for learning and development, and the design
decisions below are explained so that they can be understood, questioned and learned from. AI assistance does not
replace that work, and nothing in this repository should be read as an unreviewed, machine-only product. Where this
document records a defect or gap, it is because the SQL has not been exercised end to end.

## 3. Architecture at a glance

```mermaid
graph LR
    KAG["Kaggle dataset - (CSV in ZIP over HTTPS)"]
    ING["PRC_INGEST_KAGGLE_DATA - (Snowpark Python procedure)"]
    STG["STAGING.STG_TM_* - (Snowflake tables + streams)"]
    ODSV["ODS.VW_ODS_* - (SQL views, dedupe + MD5)"]
    ODSP["PRC_MERGE_ODS_* - (Snowflake Scripting MERGE)"]
    ODS["ODS.ODS_* - (Snowflake tables)"]
    DIMP["PRC_LOAD_DIM_* - (Scripting, SCD1/SCD2)"]
    DIM["DOMAIN.DIM_PLAYER, DIM_CLUB - (Snowflake tables)"]
    FCTP["PRC_LOAD_FCT_* - (Scripting, truncate + insert)"]
    FCT["DOMAIN.FCT_PERFORMANCE, FCT_VALUATIONS - (Snowflake tables)"]
    SPV["DOMAIN.VW_PLAYER_360 - (SQL view)"]
    LOG["UTILS.INGESTION_LOG - (Snowflake table)"]
    ORCH["UTILS.PRC_LOAD_ALL_LAYERS - (Scripting orchestrator)"]

    KAG -->|"is downloaded and unzipped by"| ING
    ING -->|"overwrites"| STG
    STG -->|"exposes change rows to"| ODSV
    ODSV -->|"feeds"| ODSP
    ODSP -->|"merges into"| ODS
    ODS -->|"is read by"| DIMP
    DIMP -->|"writes"| DIM
    ODS -->|"is read by"| FCTP
    DIM -->|"supplies surrogate keys to"| FCTP
    FCTP -->|"reloads"| FCT
    DIM -->|"provides current profile to"| SPV
    FCT -->|"provides aggregates to"| SPV
    ORCH -->|"calls in order"| ODSP
    ORCH -->|"calls in order"| DIMP
    ORCH -->|"calls in order"| FCTP
    ORCH -->|"records events in"| LOG
```

Data arrives in staging as an unchanged copy of the Kaggle CSVs, is de-duplicated and change-detected in the ODS layer,
then reshaped into a star schema. The master procedure runs the ODS merges, the dimensions, then the facts, in that
order, because facts need dimension keys.

## 4. Components

| Layer       | Schema       | Key objects                                                                                                                                     | Folder                    |
| ----------- | ------------ | ----------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------- |
| Environment | `LIONS_DB`   | database, five schemas, `LIONS_WH` (XSMALL, 60 s auto-suspend), role `LIONS_ADMIN`; Kaggle network rule, secret and external access integration | `Snowflake/00_INIT`       |
| Staging     | `STAGING`    | `STG_TM_PLAYERS`, `_CLUBS`, `_APPEARANCES`, `_VALUATIONS`, `_TRANSFERS` plus a stream each; Python ingest procedure                             | `Snowflake/01_STAGING`    |
| ODS         | `ODS`        | `ODS_PLAYERS`, `_CLUBS`, `_APPEARANCES`, `_VALUATIONS`; `VW_ODS_*` views; `PRC_MERGE_ODS_*`                                                     | `Snowflake/02_ODS`        |
| Domain      | `DOMAIN`     | `DIM_PLAYER` (SCD2), `DIM_CLUB` (SCD1), `FCT_PERFORMANCE`, `FCT_VALUATIONS`, `VW_PLAYER_360`                                                    | `Snowflake/03_DOMAIN`     |
| Utilities   | `UTILS`      | `INGESTION_LOG`, `UTL_LOG_EVENT`, `PRC_LOAD_ALL_LAYERS`                                                                                         | `Snowflake/04_UTILS`      |
| Governance  | `GOVERNANCE` | `MSK_AGENT_NAME` masking policy (defined, not attached)                                                                                         | `Snowflake/05_GOVERNANCE` |

### Lineage summary

| Output            | Built from                             | Grain                        | Refresh             |
| ----------------- | -------------------------------------- | ---------------------------- | ------------------- |
| `ODS_PLAYERS`     | `STRM_TM_PLAYERS` via `VW_ODS_PLAYERS` | one row per `PLAYER_ID`      | merge, hash-gated   |
| `ODS_APPEARANCES` | `STRM_TM_APPEARANCES`                  | one row per `APPEARANCE_ID`  | merge, hash-gated   |
| `ODS_VALUATIONS`  | player valuation stream                | one row per player and date  | merge, hash-gated   |
| `ODS_CLUBS`       | `STRM_TM_CLUBS`                        | one row per club             | merge, hash-gated   |
| `DIM_PLAYER`      | `ODS_PLAYERS` + `ODS_CLUBS`            | one row per player version   | expire and insert   |
| `FCT_PERFORMANCE` | `ODS_APPEARANCES` + both dimensions    | one row per player per match | truncate and reload |
| `FCT_VALUATIONS`  | `ODS_VALUATIONS` + `DIM_PLAYER`        | one row per valuation update | truncate and reload |
| `VW_PLAYER_360`   | current `DIM_PLAYER` + both facts      | one row per current player   | live view           |

Column-level definitions are in the DDL: [Snowflake/](../Snowflake/) and [Schema/Schema.dbml](../Schema/Schema.dbml).
Key business rules: `GOALS_PER_90` is a virtual column on `FCT_PERFORMANCE`; `G_A_PER_90` in the view is (goals +
assists) / minutes x 90; `SCOUTING_STATUS` is `SQUAD_MEMBER` when the current club name equals "London Lions", otherwise
`SCOUTING_TARGET`; market value is in euros, as supplied by the source.

## 5. Data and control flow

1. `PRC_INGEST_KAGGLE_DATA` reads the Kaggle credential from a Snowflake secret, downloads the dataset ZIP over an
   external access integration restricted to named hosts, and writes each CSV to `STG_TM_<file name>` with
   `write_pandas` (overwrite).
2. Each staging table has a stream. The `VW_ODS_*` views read the stream, keep the latest row per business key
   (`QUALIFY ROW_NUMBER()` on `METADATA$TS`) and compute a hash over the tracked columns.
3. `PRC_MERGE_ODS_*` merge those rows into `ODS_*`: insert when new, update only when the stored `MD5_HASH` differs.
   Consuming the stream inside the `MERGE` advances its offset.
4. `PRC_LOAD_DIM_CLUB` is a Type 1 merge. `PRC_LOAD_DIM_PLAYER` expires the current row when the hash changed, then
   inserts a new current row for any player with no current row.
5. `PRC_LOAD_FCT_*` truncate the fact, then insert by joining to the dimension where the event date falls between
   `EFFECTIVE_FROM` and `EFFECTIVE_TO`.
6. Every procedure calls `UTL_LOG_EVENT`, which writes to `INGESTION_LOG` and to Snowflake's event telemetry. The
   orchestrator logs an error and re-raises on failure, so the call fails visibly.

State lives only in Snowflake: table contents, stream offsets and `INGESTION_LOG`. Nothing is scheduled; a person calls
`PRC_LOAD_ALL_LAYERS()`.

## 6. Design rationale

### Three layers (staging, ODS, domain) rather than one big transformation

- **Why:** the brief asks for it explicitly ("Medallion Pipeline", `Brief/Club Profile.md`) and the project exists to
  practise the pattern. Keeping raw landing, cleaned operational records and the analytical model apart means each
  failure point is isolated: bad CSV data stays in staging, bad merge logic can be re-run from staging.
- **Gave up:** more objects and procedures (about 40 SQL files for five source files) than a dataset of this size needs.
- **Alternative not taken:** one view layer over staging, or a dbt project. Both are lighter for five tables, but would
  not exercise streams, merges or SCD logic.
- **Evidence:** documented (`Brief/Club Profile.md`, README "Layer Overview"). The ODS layer is named in the brief; the
  "Bronze/Silver/Gold" wording is not used, so the mapping is the author's reading.

### Streams plus MD5 hashes for change detection

- **Why:** the brief requires "MD5 Hashing for all entity layers to ensure idempotent loads". A stream on each staging
  table means only new rows are processed, and the hash over the tracked columns lets a merge skip rows that have not
  really changed, so re-running the procedures is safe.
- **Gave up:** the hash covers only some columns (for players: position, club, market value), so a change to, say,
  height or date of birth is never propagated. Two hash recipes also exist: string concatenation in the views and
  `ARRAY_CONSTRUCT` in the `ODS` merge procedures.
- **Alternative not taken:** compare columns directly in the `MERGE` condition, or hash every non-key column. Direct
  comparison is clearer for few columns; a full-row hash is safer.
- **Evidence:** documented (brief, README); the partial-column choice is inferred from the code.

### Business-key de-duplication in views, merge in procedures

- **Why:** the view keeps "latest row per key" logic declarative and readable, and the procedure holds the write.
  Separating them keeps the dedupe testable by selecting from the view.
- **Gave up:** a view over a stream is only meaningful until the stream is consumed, so it cannot be used for ad hoc
  re-reads after a load.
- **Alternative not taken:** a single `MERGE ... USING (subquery)` per entity, with no view.
- **Evidence:** inferred from the code.

### Player dimension is SCD Type 2; club dimension is Type 1

- **Why:** the brief asks for history of "player migrations and valuation curves". Position, club and market value are
  the attributes a scout wants versioned. A club's name and stadium are descriptive and corrections should overwrite.
- **Gave up:** `EFFECTIVE_FROM` is set to the load time, not to the date the change happened in the real world. So the
  fact joins (`match date BETWEEN EFFECTIVE_FROM AND EFFECTIVE_TO`) will match no dimension row for matches played
  before the first load, and those rows are dropped by the inner join. Point-in-time correctness is therefore not
  achieved for historical data (section 8). A date dimension is also absent.
- **Alternative not taken:** derive `EFFECTIVE_FROM` from source dates (the valuation date), or load history with a
  low-date seed row; or use a left join with an "unknown" member.
- **Evidence:** documented intent (README "point-in-time"); the limitation is inferred from the code.

### Facts are truncated and reloaded, not incremental

- **Why:** simplest correct approach for a dataset that can be rebuilt end to end, and it makes dimension key changes
  safe because facts are always re-keyed.
- **Gave up:** cost and runtime grow with data volume; no fact history; any consumer querying during a load sees an
  empty table.
- **Alternative not taken:** incremental merge with late-arriving dimension handling.
- **Evidence:** inferred from the code (`TRUNCATE TABLE` in both fact procedures).

### Surrogate keys via `IDENTITY` and declared (unenforced) constraints

- **Why:** `IDENTITY` surrogate keys keep facts independent of source IDs, which is standard Kimball practice and what
  the scenario sets out to demonstrate. Primary and foreign keys document the model.
- **Gave up:** Snowflake does not enforce these constraints, so they protect nothing at load time.
- **Alternative not taken:** hashed keys derived from natural keys, which are deterministic across reloads.
- **Evidence:** inferred from the DDL.

### Master orchestration procedure with central logging, run by hand

- **Why:** one entry point makes the load order explicit and a single log table gives one place to see what ran. No
  scheduler is used because there is no live feed and the project is a learning exercise.
- **Gave up:** no tasks or dependencies, so nothing runs automatically; no retry; the log lacks row counts per run in
  the summary event.
- **Alternative not taken:** Snowflake tasks in a DAG (the sibling project `techtrend-database` does use tasks for its
  ODS merges).
- **Evidence:** documented in the README ("sequential 3-phase pipeline"); the "no scheduler" reason is inferred.

### Ingestion by a Python stored procedure with external access

- **Why:** it keeps the whole pipeline inside Snowflake, so the project can be reproduced from the repository without a
  separate ETL host. The secret is held in a Snowflake secret object, not in code, and the network rule limits egress to
  three named hosts.
- **Gave up:** the procedure pins one dataset version, downloads the whole ZIP into memory each time, and loads with
  `overwrite=True`, which replaces the staging table (and breaks the stream on it, section 8).
- **Alternative not taken:** `COPY INTO` from an external stage after downloading the files separately, which is
  incremental-friendly and conventional.
- **Evidence:** documented in README "Technical Setup: Kaggle API Ingestion"; the trade-off is inferred.

### Governance kept minimal: one role, one masking policy

- **Why:** the only sensitive attribute in a public football dataset is the agent name. The brief mentions masking of
  "sensitive player financial data", but the scenario does not need a full role model.
- **Gave up:** the masking policy is defined but its `ALTER TABLE ... SET MASKING POLICY` statement is commented out and
  it names a role (`LIONS_DIRECTOR_FOOTBALL`) that no script creates. Everything is granted to a single `LIONS_ADMIN`.
  There are no row access policies and no read-only analyst role.
- **Alternative not taken:** role hierarchy with functional roles and tag-based masking, as in the sibling projects.
- **Evidence:** documented in the file's own comment ("Applying to staging for demonstration"); the rest is inferred.

### Naming and folder numbering

- **Why:** numbered folders (`00_INIT` to `05_GOVERNANCE`) give a deployment order that matches the README sequence;
  prefixes (`STG_`, `ODS_`, `DIM_`, `FCT_`, `VW_`, `PRC_`, `UTL_`) make an object's layer obvious in any query.
- **Gave up:** the numbering is not fully consistent: `04_UTILS` is deployed before staging in the README, and two
  `INGESTION_LOG` definitions exist.
- **Alternative not taken:** migration-tool versioning (for example schemachange `V1__...`).
- **Evidence:** documented (README Deployment Sequence, project structure).

### Test and sample data approach

- **Why:** the project uses the real public Transfermarkt dataset (about 211 MB per the metadata file) rather than a
  hand-built sample, so volumes and messy values are realistic. The metadata JSON is kept in `Test_Data/`; the data
  itself is fetched on demand and is not in the repository.
- **Gave up:** no small deterministic fixture, so no assertions about expected row counts or SCD outcomes.
- **Alternative not taken:** a seed CSV of a few players and matches with known expected results.
- **Evidence:** documented (`Test_Data/player-scores-metadata.json`, README ingestion section).

### Safe re-runs for tables: `CREATE TABLE IF NOT EXISTS`

- **Why:** commit `0ff5dc30d` ("stop re-runs wiping data") records that `CREATE OR REPLACE TABLE` emptied tables on
  every run. `CREATE OR ALTER` was rejected there because it does not support the virtual column in `FCT_PERFORMANCE`,
  and `UNIQUE` and inline foreign key support was unconfirmed. The same commit says it was not run against Snowflake.
- **Gave up:** scripts no longer change an existing table; schema changes need an explicit `ALTER TABLE`.
- **Alternative not taken:** `CREATE OR ALTER TABLE`.
- **Evidence:** documented (commit `0ff5dc30d`, README "Re-running the scripts").

## 7. Quality and testing

There are no automated tests, no data quality checks (the governance folder contains only masking) and no SQLFluff
configuration in this folder. The commit above mentions SQLFluff rule relaxations in the repository-level setup.
Validation so far is manual. The built-in checks are the log table and the row counts each merge writes to it. A failure
would show as an `ERROR` row in `UTILS.INGESTION_LOG` and an exception from the orchestrator. This document did not
execute any SQL.

## 8. Constraints, limitations and known gaps

- **Re-run hazard (fixed):** `01_CREATE_ENV.sql` used `CREATE OR REPLACE DATABASE`, `SCHEMA` and `ROLE`, which would
  replace the existing objects, not preserve them, if re-run on a populated database (a replaced table survives only in
  Time Travel, and its grants are not copied without `COPY GRANTS`). It now uses `CREATE ... IF NOT EXISTS`, so a re-run
  keeps data and grants. Not run against Snowflake after the change.
- **Least privilege (2026-11-07):** `01_CREATE_ENV.sql` no longer runs as `ACCOUNTADMIN`, and `03_INGESTION_INFRA.sql`
  uses it for one grant only. `USERADMIN` creates `LIONS_ADMIN`, `SYSADMIN` creates and owns the database and warehouse,
  and for the Kaggle external access integration `ACCOUNTADMIN` grants `CREATE INTEGRATION ON ACCOUNT` to `LIONS_ADMIN`
  (Snowflake's documentation says this privilege "must be granted by the ACCOUNTADMIN role", checked 2026-11-07), which
  then creates the network rule, secret and integration. It grants itself `USAGE` and `READ` on the secret and `USAGE`
  on the integration, because the documentation does not say that owning a secret implies them. The secret uses
  `IF NOT EXISTS` so a re-run does not overwrite real credentials; the network rule and integration hold no data and
  still use `CREATE OR REPLACE`. SQLFluff cannot parse the network rule or integration statements, so each carries
  `-- noqa: PRS`. Snowflake's own pages disagree on one point: the `CREATE EXTERNAL ACCESS INTEGRATION` reference lists
  a separate account privilege of that name as required, while the developer guide and the `GRANT` syntax name only
  `CREATE INTEGRATION`. The script grants `CREATE INTEGRATION`, which the privileges page says allows creating "an
  integration of any type". An insufficient-privileges error on a live account would mean the separate privilege is
  needed. None of this has been run against Snowflake.
- **Teardown (2026-11-07):** `02_TEARDOWN_ENV.sql` now runs as `SYSADMIN` (database, warehouse) then `USERADMIN` (role),
  not `ACCOUNTADMIN`. It carries the marker `-- sql-quality: allow-drop`, which the repository's SQL quality check
  (`.claude/scripts/validate_sql_quality.py`) now accepts so that a teardown script can contain `DROP`. The marker skips
  only the `DROP` check. Not run against Snowflake.
- **Stream name mismatch:** `VW_ODS_VALUATIONS` reads `STRM_TM_PLAYER_VALUATIONS`, but the staging script creates
  `STRM_TM_VALUATIONS`, and Kaggle's `player_valuations.csv` would be auto-created as `STG_TM_PLAYER_VALUATIONS` by the
  ingest procedure. The valuation path therefore needs reconciling. `TODO: verify` on a live account.
- **Stream breakage:** `write_pandas(..., overwrite=True)` replaces the staging table, which can leave a stream on the
  old table stale. `TODO: verify`.
- **Point-in-time joins** rely on `EFFECTIVE_FROM` equal to load time (section 6), so historical facts may be dropped.
- **Duplicate objects:** `PRC_MERGE_PLAYERS`, `_CLUBS`, `_APPEARANCES`, `_VALUATIONS` and `PRC_LOAD_ALL` duplicate the
  `PRC_MERGE_ODS_*` and `PRC_LOAD_ALL_LAYERS` set with a different hash recipe and no logging. `INGESTION_LOG` is
  defined twice with different columns, and `PRC_LOAD_ALL` writes to the one the logging procedure does not use.
- **Masking policy unattached;** a referenced role does not exist; no row access policies.
- `DIM_CLUB` merge compares `DW_INSERT_TS` with `DW_UPDATE_TS`, so updates re-apply on each run once an update exists.
- `Brief` and README name fictional staff; the author line in the README is a team label, not a person.
- The README status badge "Production-Ready" overstates the current evidence.

## 9. Running and extending

Follow the [README](../README.md) deployment sequence. Extend by adding a staging table with a stream, a `VW_ODS_` view,
a `PRC_MERGE_ODS_` procedure, then a dimension or fact loader, and register the calls in `PRC_LOAD_ALL_LAYERS` in
dependency order. Change the view, merge procedure and `Schema.dbml` together. Use `ALTER TABLE` for any column change.
`00_INIT/01_CREATE_ENV.sql` is now safe to re-run: it creates the database, schemas and role only if they are missing.

## 10. Rationale (confirmed by the owner)

Confirmed by Elliott Fairhall on 2026-11-07. This reasoning was first reconstructed from the code and commit history;
the owner has since agreed it is correct, so it is now the stated rationale rather than an inference.

- The ODS layer was kept separate from the domain layer to exercise stream and merge patterns even though the dataset
  could be modelled directly (reconstructed from the code and brief).
- `EFFECTIVE_FROM` is load time because the first version was written to demonstrate the SCD2 mechanics, not to model
  real-world validity dates.
- Fact reloads use truncate and insert as a deliberate simplification, intended to be replaced if volumes grow.
- Two parallel sets of procedures (`PRC_MERGE_*` and `PRC_MERGE_ODS_*`) came from an earlier simpler version being
  superseded by a logged version, with the old one left in place.
- The masking policy and single role are placeholders for a fuller governance design, not the intended final state.
- The Python ingest procedure was chosen so the project is self-contained in Snowflake, accepting the overwrite load.
