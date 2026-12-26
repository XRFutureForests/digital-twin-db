# Runbook — digital-twin-db

Bring the stack up, load data into it, query it, and recover it. For what the database is and
the variant model that shapes it, see [README.md](README.md).

---

## 1. Start the stack

`docker/.env` carries the passwords, JWT secrets and API keys. It is gitignored. Get the team's
copy from the password manager, or create your own from the template and generate every secret
(§9):

```bash
cp docker/.env.example docker/.env     # then replace every CHANGE_ME value
```

`.env.example` alone does not start a working stack: its keys are placeholders.

```bash
cd docker
docker compose up -d      # first run builds the db image and pulls the rest; later ~30 s
docker compose ps         # every service should read "healthy"
```

Run compose from `docker/` — there is no compose file at the repo root.

| Access point | URL |
|--------------|-----|
| Supabase Studio | <http://localhost:54323> — no login on this port; Kong's `:8000/` route asks for `DASHBOARD_USERNAME` / `DASHBOARD_PASSWORD` |
| REST API (Kong) | <http://localhost:8000/rest/v1> |
| PostgreSQL | `localhost:5432` — Supavisor pooler; user `postgres.<POOLER_TENANT_ID>` (e.g. `postgres.digital-forest-twin-local`), password `POSTGRES_PASSWORD` |

If a service shows `Exit` or `Restarting`:

```bash
docker compose logs <service-name>
```

Symptom-by-symptom: [docs/troubleshooting.md](docs/troubleshooting.md). Container stack
reference: [docs/docker/README.md](docs/docker/README.md).

---

## 2. Python environment

```bash
conda env create -f environment.yml     # from the repo root
conda activate digital-twin-db
```

`environment.yml` pulls `pylometree` from the University of Freiburg GitLab, which needs
university access. Outside the university, comment that line out and skip volume-calibration
features.

---

## 3. Load data

The database initialises with lookup tables but no forest data. Import in this order so foreign
keys resolve:

```mermaid
flowchart LR
    V["0 · baseline seed<br/>scenario + measured variant"] --> T["1 · import_trees.py<br/>tree measurements"] --> S["2 · ingest_sensor_data.py<br/>sensors, then readings"] --> L["3 · link_sensors_to_trees.py<br/>match serial prefix to sensor_ref"]
```

### Trees

Every tree belongs to one forest state (variant), so the variant exists before its trees. The
baseline seeds create each site's `natural_growth` scenario with its measured `baseline_2025`:

```bash
docker exec -i dftdb-db psql -U supabase_admin -d postgres < scripts/seed/ecosense_baseline_variant.sql
docker exec -i dftdb-db psql -U supabase_admin -d postgres < scripts/seed/mathisle_baseline_variant.sql
python scripts/import/import_trees.py data/imports/ecosense_trees_import.csv --variant baseline_2025   # 1,495 trees
python scripts/import/import_trees.py data/imports/mathisle_trees_import.csv --variant baseline_2025   # 730 trees
python scripts/import/import_trees.py <csv> --variant baseline_2025 --dry-run                         # validate only

# a site that already has trees: every row is matched against them (XRFF-728)
python scripts/import/import_trees.py <csv> --variant <name> --campaign <campaign_name> --dry-run   # shows the matching
```

The tree's scenario and variant type follow from the variant. A missing coordinate, or a plot
number that does not exist at the row's site, stops the import.

**Matching.** Where the site already has trees, each row becomes an observation of its campaign
(column `CampaignID`, or `--campaign` for rows without one; required there) and
`trees.record_observation_matches()` decides it
([docs/variant-scenario-model.md](docs/variant-scenario-model.md#observations-and-re-identification)):

| Decision | What the import does |
|---|---|
| matched | the tree row keeps the existing `tree_entity_id`; if that tree is already in the target variant, the row is skipped, so importing the same file twice adds nothing |
| new | a tree row with a fresh `tree_entity_id` |
| ambiguous | held back; review with `GET /rest/v1/current_entity_matches?decision=eq.ambiguous`. `--ambiguous-as-new` imports them as new trees and records that decision |

The dry run prints these counts and rolls everything back. The first import at a site with no
trees has nothing to match against and needs no campaign; that is the rebuild order above.
Trees on the same spot as another (multi-stem clumps) are told apart by `TreeNumber` and
`SpeciesID`, so keep both in the CSV. Re-importing the ECOSENSE inventory CSV into `baseline_2025`
matches all 1,495 rows to their own tree and adds nothing; without tree numbers and species,
44 of them (38 share exact coordinates with another tree) would be held back.

Preparing your own CSV — column mapping, coordinate transform, unit conversion, species
lookup, with worked Python and R examples:
[data/templates/DATA_PREPARATION_GUIDE.md](data/templates/DATA_PREPARATION_GUIDE.md).

### Sensors — any provider

Ingestion is provider-agnostic. `ingest_sensor_data.py` loads sensors and readings from any
CSV or JSON via the two source-agnostic bulk RPCs (`bulk_upsert_sensors`,
`bulk_insert_readings`). Both are **idempotent** — re-running the same export is always safe.
The file names below are placeholders for your own export.

```bash
python scripts/import/ingest_sensor_data.py sensors  <sensors.csv> --dry-run
python scripts/import/ingest_sensor_data.py sensors  <sensors.csv>
python scripts/import/ingest_sensor_data.py readings <readings.json>

# different column names in the source
python scripts/import/ingest_sensor_data.py sensors <vendor_export.csv> \
    --mapping <vendor_mapping.json>

python scripts/import/link_sensors_to_trees.py
```

A mapping file is a flat JSON object of `{"source_column": "rpc_field_name"}`.
`ingest_sensor_data.py --help` lists required fields, `position` vs `latitude`/`longitude`,
and the valid `quality` values.

The lab's own sensor data comes from two connector repos, each with its own README:
[aquarius-connector](https://gitlab.uni-freiburg.de/xr-future-forests-lab/aquarius-connector)
(talks to this database through the same two RPCs) and
[open-data-connector](https://gitlab.uni-freiburg.de/xr-future-forests-lab/open-data-connector)
(weather, climate, soil).

### Reference data

Lookups live as CSVs in `data/lookups/` and refresh without a rebuild:

```bash
python scripts/admin/refresh_lookups.py            # all tables
python scripts/admin/refresh_lookups.py taxa       # one table
python scripts/admin/refresh_lookups.py --list
```

> **A data fix needs both the migration and the CSV.** Correcting a value only in a migration
> means the next rebuild reverts it, because init reloads from CSV. Change both.

Table reference: [data/README.md](data/README.md). All scripts:
[scripts/README.md](scripts/README.md).

### Scenarios and growth variants

Scenarios are location-scoped and created per site by the seed scripts, not loaded from a
global CSV. Copy the pattern in `scripts/seed/ecosense_baseline_variant.sql`: it creates the
scenario and its `baseline_2025` variant, which `import_trees.py --variant baseline_2025` then
fills. Growth variants on top are written by `silva-connector`, chained via
`parent_variant_id`. Deleting a variant deletes its trees.

`variant_types` (original, simulated_growth, repeat_measurement, …) load from
`data/lookups/variant_types.csv` on init.

Model and query patterns: [docs/variant-scenario-model.md](docs/variant-scenario-model.md).

---

## 4. Query it

### REST

```bash
export ANON_KEY=...    # from docker/.env

curl "http://localhost:8000/rest/v1/species" -H "apikey: $ANON_KEY"
curl "http://localhost:8000/rest/v1/ue_trees?variant_id=eq.2" -H "apikey: $ANON_KEY"
```

**Always filter on variant.** `trees.trees` holds measured trees alongside their SILVA
projections; an unfiltered query multiplies your stand.

Endpoint reference: [docs/api-spec.md](docs/api-spec.md). Query patterns per client:
[docs/data-access-guide.md](docs/data-access-guide.md).

### psql

`dftdb-db` publishes no host port, so admin work goes through the container:

```bash
docker exec -it dftdb-db psql -U postgres          # queries
docker exec -it dftdb-db psql -U supabase_admin    # DDL, seeds, dumps (owns the custom schemas)
```

```sql
\dn                          -- list schemas
\dt trees.*                  -- list tables in a schema
SELECT * FROM shared.taxa LIMIT 5;
```

For a file: `MSYS_NO_PATHCONV=1 docker exec -i dftdb-db psql -U supabase_admin -d postgres < file.sql`.

Host-side Python scripts connect through `scripts/utils/db.py` in the `digital-twin-db` conda
environment.

### Unreal

| Setting | Local | Server |
|---|---|---|
| API base URL | `http://localhost:8000/rest/v1` | `https://dt.unr.uni-freiburg.de/db/rest/v1` |
| `apikey` | `ANON_KEY` from `docker/.env` | the server's `ANON_KEY` |

The tree-placement endpoint is `/rest/v1/ue_trees` — a flat, pre-joined view carrying lat/lon,
species name, height, DBH and scenario in one query; filter it on `variant_id`. If you moved
Kong off 8000 (`KONG_HTTP_PORT`), change the base URL to match. Blueprint setup and PCG
integration are in the knowledge hub, `05-PRESENTATION-TIER/data-fetcher-guide`.

---

## 5. Triggering a connector run

Jobs are queued through a Postgres RPC on `/rest/v1/`, not an Edge Function. See
[docs/requesting-a-job.md](docs/requesting-a-job.md).

**This repo ships no Edge Functions and the stack no longer runs the Edge Runtime** (removed
2026-11-09, XRFF-661, together with the unused Realtime service). The Deno runtime has no
conda, no R, no Blender and no PDAL, so it could not execute the work this project runs, and
PostgREST already provides the authentication a function would have to hand-roll.

---

## 6. Schema changes, reset and rebuild

### Applying a schema change

1. Add the migration under `supabase/migrations/` (workflow: [AGENTS.md](AGENTS.md#schema-migrations)).
   It is the one chain: the image builds a fresh database from it, so there is nothing to mirror.
2. Apply it to the running dev database as `supabase_admin`:

   ```bash
   docker exec -i dftdb-db psql -U supabase_admin -d postgres < supabase/migrations/<file>.sql
   docker exec dftdb-db psql -U supabase_admin -d postgres -c "NOTIFY pgrst, 'reload schema'"
   ```

3. Regenerate the schema docs and commit both files with the migration:

   ```bash
   python scripts/utils/generate_schema_docs.py           # writes docs/database-dictionary.md + docs/database-erd.dbml
   python scripts/utils/generate_schema_docs.py --check   # exit 1 if either is stale
   ```

**The `db` image bakes `supabase/migrations/`.** A bare `up -d` reuses the old baked SQL;
after any schema change, rebuild the image before the next fresh init:

```bash
cd docker && docker compose build db && docker compose up -d db
```

### Full rebuild

`docker compose down -v` **deletes all data** (both named volumes). Back up first (§7).

```bash
# 1. wipe volumes, rebuild the baked image, boot (init scripts run on first boot)
cd docker
docker compose down -v --remove-orphans
docker compose build db
docker compose up -d
cd ..

# 2. seeds and trees, all SQL as supabase_admin (it owns the custom schemas);
#    the baseline variants first: every tree belongs to one
docker exec -i dftdb-db psql -U supabase_admin -d postgres < scripts/seed/ecosense_baseline_variant.sql
docker exec -i dftdb-db psql -U supabase_admin -d postgres < scripts/seed/mathisle_baseline_variant.sql
python scripts/import/import_trees.py data/imports/ecosense_trees_import.csv --variant baseline_2025
python scripts/import/import_trees.py data/imports/mathisle_trees_import.csv --variant baseline_2025

# 3. further seeds
# required after every ecosense import: import_trees.py writes stem_number = 1 only
docker exec -i dftdb-db psql -U supabase_admin -d postgres < scripts/seed/ecosense_zwisel_stem.sql
# 396 ecosense TLS canopy heights -> yield-table heights; before the derived-value fills
docker exec -i dftdb-db psql -U supabase_admin -d postgres < scripts/seed/ecosense_canopy_height_fix.sql
# ECOSENSE beech heights from the matched TLS stems; after the canopy fix, before the derived-value
# fills (needs lidar-to-unreal beside this repo; dry run without --apply)
python scripts/import/import_tls_heights.py --apply
# thin trees still at canopy height (no sure scan of their own) -> curve of the scanned trees;
# fill_missing_heights.py refuses to fit while any are left (preview without --apply)
python scripts/import/replace_canopy_heights.py --apply
# fully mapped sites: one census plot per site, existing plots under it (stand summaries need it)
docker exec -i dftdb-db psql -U supabase_admin -d postgres < scripts/seed/census_site_plots.sql
# campaigns of both sites, ECOSENSE inventory extent as its census plot, first observations;
# after census_site_plots.sql, which would put the convex hull back
docker exec -i dftdb-db psql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -1 < scripts/seed/ecosense_mathisle_campaigns.sql
# ECOSENSE leaves-on TLS stems as observations matched to the inventory (needs lidar-to-unreal's
# data/output/ecosense_tls_reference/reference_trees.csv; dry run without --apply)
python scripts/import/import_tls_observations.py --apply
# optional: species-default roots and crown foliage profiles
docker exec -i dftdb-db psql -U supabase_admin -d postgres < scripts/seed/root_and_foliage_defaults.sql
# Integrate+ marteloscopes from GBIF (Klosterwald, Rosskopf, Mooswald): trees with their
# tree-related microhabitats (XRFF-692); same shape, needs the microhabitat lookups loaded
python scripts/import/import_marteloscopes.py fetch
python scripts/import/import_marteloscopes.py sql
docker exec -i dftdb-db psql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 < data/tmp/marteloscopes_import.sql
# predicted microhabitats for the baseline trees (XRFF-693), after the marteloscopes, which
# recalibrate the model; `validate` prints predicted vs measured per marteloscope
python scripts/import/predict_microhabitats.py fetch
python scripts/import/predict_microhabitats.py apply --location ecosense mathisle

# 4. derived values, in this order (each takes --dry-run). Heights are fitted per species to
#    the measured trees; a changed height clears crown, volume, age and biomass for the rest.
#    Only empty heights are filled; rewriting filled ones needs --refit N (XRFF-831).
python scripts/import/fill_missing_heights.py
(cd ../silva-connector && docker compose -f docker/docker-compose.yml run --rm silvar \
   Rscript /work/scripts/fill_allometry.R)          # crown + volume; needs PGPASSWORD
python scripts/import/fill_missing_ages.py      # projected trees only; age from height is suspended
python scripts/import/fill_missing_biomass.py

# 5. sensors and readings: run aquarius-connector and open-data-connector (see their READMEs),
#    then link sensors to trees
python scripts/import/link_sensors_to_trees.py
```

The Python importers connect as `postgres` for DML; that is fine. Growth variants come from
`silva-connector` afterwards.

**Missing tables after a fresh start** = the image was not rebuilt. **Studio or Kong not
reachable** = `analytics` is not healthy yet; `docker compose restart analytics`, wait ~15 s,
then `restart studio kong`. **Port already in use** = find the holder (`netstat -ano |
findstr :5432` / `ss -tlnp | grep 5432`) or change the mapping in `docker/.env`.
**Volumes fail after a Docker Desktop restart on Windows** = stale WSL bind-mount paths;
persistent state is on named volumes for exactly this reason, restart Docker Desktop and
`up -d`.

More: [docs/troubleshooting.md](docs/troubleshooting.md).

---

## 7. Operate

### Health

```bash
docker compose ps                                              # every service "healthy"
docker compose exec db pg_isready -U postgres
curl -s -o /dev/null -w "%{http_code}\n" http://localhost:8000/rest/v1/ -H "apikey: $ANON_KEY"   # 200
python scripts/utils/check_db_schema.py
python scripts/utils/generate_schema_docs.py --check          # schema docs match the database
```

### Logs

```bash
docker compose logs -f                                         # everything, live
docker compose logs --tail 500 db | grep -i error
docker compose logs --no-color > logs-$(date +%Y%m%d).log
docker stats
```

### Backup

Dump as `supabase_admin` — `postgres` is not a superuser and owns none of the custom objects.
This is the same dump the server's `dt-db-backup` timer writes nightly
(`scripts/server/backup-db.sh`, to `/media/data/dftdb/backups/dftdb_*.sql.gz`, 30 days kept):

```bash
docker exec dftdb-db pg_dump -U supabase_admin -d postgres \
    --exclude-table-data='sensor.sensor_readings' \
  | gzip > dftdb_$(date +%Y%m%d_%H%M%S).sql.gz
```

`sensor.sensor_readings` is dumped as structure only; its rows are re-fetched with
aquarius-connector after a restore.

### Restore

Restore into a scratch database, verify it, then take what you need from it. Do not restore
over the live database with `pg_restore --clean`; that path is not supported here.

```bash
# 1. empty scratch database, then load the dump (~50 s)
docker exec dftdb-db psql -U supabase_admin -d postgres -c "CREATE DATABASE restore_check"
gunzip -c dftdb_<stamp>.sql.gz | docker exec -i dftdb-db psql -U supabase_admin -d restore_check
```

Expect four errors `function graphql_public.graphql(...) does not exist`; they are harmless.

2. Verify: compare row counts of `trees.trees`, `trees.growth_simulations`, `shared.variants`,
   `sensor.sensors`, `auth.users` and `SELECT count(*) FROM pg_policies` between
   `restore_check` and `postgres`. `sensor.sensor_readings` is empty by design.
3. Copy the needed tables from `restore_check` into `postgres` (for example
   `pg_dump --data-only -t <schema.table>` piped into `psql`, after emptying the target), or
   point the stack at the restored database (`POSTGRES_DB` in `docker/.env`, then
   `up -d --force-recreate`; this variant was not part of the 2026-10-30 check).
4. Re-sync sensor readings with aquarius-connector, then
   `DROP DATABASE restore_check`.

Last verified on dev 2026-10-30: trees (180,225 rows), growth simulations, variants, sensors,
`auth.users` and the policy count matched the live database.

### Rotating credentials

The database password and API keys live in `docker/.env` here, but **three other places
hold copies**. Rotate the database first, then every consumer, then verify; there is no CI
and no secret store, so nothing else will tell you a consumer broke.

Dev and the server have **separate** secrets since 2026-11-09 (XRFF-661): until then the
server's `docker/.env` was a copy of dev's, so every dev checkout held keys that worked against
dt.unr. Never copy a `.env` between hosts; generate each host's secrets on that host.

**The database password** (`POSTGRES_PASSWORD`) is set once, at init, on seven roles:
`authenticator`, `pgbouncer`, `postgres`, `supabase_admin`, `supabase_auth_admin`,
`supabase_functions_admin`, `supabase_storage_admin`. `dashboard_reader` has its own. To change it
on a running cluster (done on dt.unr 2026-11-09, XRFF-662):

1. Back up `docker/.env` and silva-connector's `docker/.env`.
2. `ALTER ROLE … WITH PASSWORD` for all seven in one transaction. Run it as `supabase_admin` over
   `psql -h 127.0.0.1` inside `dftdb-db`: loopback inside the container is `trust`. For the same
   reason, a password test must connect to the container's network address, not 127.0.0.1.
3. Delete the pooler's tenant: `DELETE FROM _supavisor.tenants WHERE external_id = '<POOLER_TENANT_ID>'`
   in the `_supabase` database. The tenant stores `pgbouncer`'s password, and `pooler.exs` only
   creates a missing tenant, so without this the pooler keeps the old password and every pooled
   connection fails, the dashboard's among them. The pooler recreates the tenant when it starts.
4. Write the new value into `docker/.env` (`POSTGRES_PASSWORD`) and silva-connector's
   `docker/.env` (`PGPASSWORD`), then `docker compose up -d --force-recreate` and
   `docker restart dtdash-nginx`. The job runner and the backup read `docker/.env` themselves.

| # | Destination | Keys | Notes |
|---|---|---|---|
| 1 | `digital-twin-db/docker/.env` | `POSTGRES_PASSWORD`, `ANON_KEY`, `SERVICE_ROLE_KEY`, `JWT_SECRET` | Source of truth. Changing `JWT_SECRET` invalidates both API keys — regenerate them with `python scripts/utils/generate_jwt.py` |
| 2 | `aquarius-connector/.env` | `SERVICE_ROLE_KEY`, `SUPABASE_URL` | REST client; a stale key fails every sync |
| 3 | silva-connector | `PGPASSWORD` in the shell (or `docker/.env`) | libpq as `postgres`; see `silva-connector/docker/.env.example` |
| 4 | `digital-twin-dashboard/docker/.env` | `DB_PASSWORD`, `POOLER_TENANT_ID` | Through `dftdb-pooler`; the tenant id must match this stack's |

The portal and job page (`web/portal/config.js`, `web/jobs/config.js`) carry `ANON_KEY` too;
rewrite them after a `JWT_SECRET` change.

After step 1 recreate the stack — a `restart` is not enough, env is baked at container
creation:

```bash
cd docker && docker compose up -d --force-recreate
```

Verify: the API (`curl …/rest/v1/species?limit=1` → 200), `python -m
aquarius_connector.find_active_sensors` in aquarius-connector (read-only), a silva-connector
`--dry-run`, and `docker logs dtdash-shiny --tail 20` after recreating the dashboard.

### Emergency

```bash
cd docker && docker compose down && docker compose up -d      # full stack restart, keeps data
```

Rollback to the last backup: the restore recipe above.

---

## 8. Production

Deployment to `dt.unr.uni-freiburg.de` — TLS, Kong routing, NFS-backed `PGDATA`, and the
constraints that shaped them: [docs/deployment-guide.md](docs/deployment-guide.md).
Requesting jobs from there: [docs/requesting-a-job.md](docs/requesting-a-job.md).

Traps recorded there, because each cost days:

- **The API is served at `/db/` on 443** because a campus ACL blocks every other port; only
  `rest`, `auth` and `storage` are proxied — Studio is not, it needs an SSH tunnel.
- **Never name a compose service something campus DNS also resolves.** The service name
  `auth` resolved to a university web host, and Kong sent every `/auth/v1/` request off the
  machine for a week. A dev machine cannot reproduce this class of bug.
- **`nginx.conf` is a single-file bind mount**: a reload does nothing and `nginx -t` passes
  on the stale file — force-recreate the container.
- **The TLS certificate renews on `dt-renew-ssl.timer`**; verify it actually renewed before
  2026-12-01 rather than trusting a green timer (XRFF-421).
- **Signup is closed** (`DISABLE_SIGNUP=true`, XRFF-435); curators create accounts in the
  portal at `/portal/account/` ([docs/data-access-guide.md](docs/data-access-guide.md#user-management)).
  Mail does not leave the host, so passwords are handed over, not mailed.
- **The portal (`web/portal/`) is served by the dashboard's nginx** at `/portal/`, beside
  `/jobs/`, and `/` redirects there. Its `config.js` is written at deploy time, like the job
  page's — see [web/portal/README.md](web/portal/README.md).

---

## 9. Reference

### Environment variables (`docker/.env`, from `docker/.env.example`)

Secrets — change before any use:

| Variable | Generate with | Purpose |
|---|---|---|
| `POSTGRES_PASSWORD` | `openssl rand -base64 32` | PostgreSQL superuser |
| `JWT_SECRET` | `openssl rand -base64 32` | JWT signing secret |
| `ANON_KEY`, `SERVICE_ROLE_KEY` | `python scripts/utils/generate_jwt.py` | Supabase role JWTs |
| `DASHBOARD_PASSWORD` | `openssl rand -base64 32` | Studio login (via Kong) |
| `SECRET_KEY_BASE` | `openssl rand -base64 48` | Supavisor session key (≥ 64 chars) |
| `VAULT_ENC_KEY` | `openssl rand -hex 16` | Supavisor vault key (32 hex) |
| `PG_META_CRYPTO_KEY` | `openssl rand -base64 32` | pg-meta |
| `LOGFLARE_PUBLIC_ACCESS_TOKEN`, `LOGFLARE_PRIVATE_ACCESS_TOKEN` | two different random strings ≥ 20 chars | Logflare |

Configuration (defaults from `.env.example`):

| Variable | Default | Notes |
|---|---|---|
| `POSTGRES_HOST`, `POSTGRES_DB`, `POSTGRES_PORT` | `db`, `postgres`, `5432` | `POSTGRES_PORT` is both the database's internal port and the pooler's host port (server: 5433) |
| `DASHBOARD_USERNAME` | `supabase` | |
| `KONG_HTTP_PORT`, `KONG_HTTPS_PORT` | `8000`, `8443` | server: 8001 |
| `POOLER_PROXY_PORT_TRANSACTION` | `6543` | |
| `POOLER_TENANT_ID` | `digital-forest-twin-local` | pooler username is `postgres.<POOLER_TENANT_ID>` |
| `POOLER_DEFAULT_POOL_SIZE`, `POOLER_MAX_CLIENT_CONN`, `POOLER_DB_POOL_SIZE` | `20`, `100`, `5` | |
| `PGRST_DB_SCHEMAS` | `public,storage,graphql_public,shared,point_clouds,trees,sensor,environments,imagery` | schemas PostgREST exposes |
| `SITE_URL`, `API_EXTERNAL_URL`, `SUPABASE_PUBLIC_URL` | `localhost` URLs | server: `https://dt.unr.uni-freiburg.de/db` |
| `DISABLE_SIGNUP` | `true` | accounts are created by curators (XRFF-435) |
| `PGDATA_PATH`, `STORAGE_PATH` | unset (named volume `db-data`, `./volumes/storage`) | server: `/media/data/dftdb/{pgdata,storage}` |
| `POSTGRES_SHARED_BUFFERS`, `POSTGRES_EFFECTIVE_CACHE_SIZE`, `POSTGRES_WORK_MEM` | unset (compose defaults `1GB`, `4GB`, `16MB`) | server: `2GB`, `8GB`, `16MB` |

Provider credentials (Aquarius, …) live in the connector repos, never here.

### The dashboard's database role

The dashboards read as `dashboard_reader` (migration `20261102180000`): a member of `anon`, so
row-level security applies and they see public datasets only. The migration creates it without
a login. Give it one on each host, put the same password into
`digital-twin-dashboard/docker/.env` (`DB_USER=dashboard_reader`, `DB_PASSWORD=...`), and
recreate the Shiny container:

```bash
PW=$(openssl rand -base64 32 | tr -d '/+=')
docker exec -i dftdb-db psql -U supabase_admin -d postgres -q \
    -c "ALTER ROLE dashboard_reader WITH LOGIN PASSWORD '$PW'"
```

Through the pooler the user is `dashboard_reader.<POOLER_TENANT_ID>`. A new table the dashboard
must read needs `GRANT SELECT ... TO anon`, which `dashboard_reader` inherits.

### The planning app's database role

The forest management planning app (a partner Shiny app) connects as `planning_app` (migration
`20261202100000`). Per session it switches to `anon` or, after the user's Supabase login, to
`authenticated` with the user's JWT claims, so row-level security applies as through the REST
API. It holds no rights of its own and cannot become `service_role`. Never give the app
`postgres` (bypasses row-level security) or the `SERVICE_ROLE_KEY`; its accounts are made through
the portal like any other. Give it a login on each host, as for `dashboard_reader`, and put the
password into the app's environment (`FOREST_TWIN_DB_USER=planning_app`):

```bash
PW=$(openssl rand -base64 32 | tr -d '/+=')
docker exec -i dftdb-db psql -U supabase_admin -d postgres -q \
    -c "ALTER ROLE planning_app WITH LOGIN PASSWORD '$PW'"
```

### Service start order (from `docker-compose.yml`)

```
vector → db → analytics → { studio, kong, auth, rest, meta, supavisor }
imgproxy ─┐
rest ─────┴→ storage (also needs db)
mail (no dependencies)
```

If studio or kong will not start, check `analytics` first. Compose service names differ from
container names in one place: `supavisor` is `dftdb-pooler`.

### Ports (dev)

| Service | Host | Container |
|---|---|---|
| Studio | 54323 | 3000 |
| Kong (REST, Auth, Storage) | 8000 / 8443 | 8000 / 8443 |
| Postgres via Supavisor (session) | 5432 | 5432 |
| Supavisor transaction pooler | 6543 | 6543 |
| Mail (inbucket, dev only — forwards nothing) | 2500 / 9000 / 1100 | 2500 / 9000 / 1100 |
| Analytics (Logflare) | 4000 | 4000 |

Kong and the pooler listen on the loopback addresses only (127.0.0.1 and ::1), on dev and on the
server: the server's nginx reaches Kong over the Docker network, the dashboard reaches the pooler
the same way, and anyone else would bypass nginx's network header. On the server Kong is on
**8001** and Postgres on **5433**; the public surface is 443 only.
