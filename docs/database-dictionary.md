# Data Dictionary

> **Generated** by `scripts/utils/generate_schema_docs.py` from the database, as of migration
> `20261224200000_growth_simulations_base_tree_index`. Do not edit by hand: change the schema (and its `COMMENT ON`s) with a
> migration, then regenerate. The descriptions are the comments stored in the database.
> How the schemas fit together, conventions and design notes: [database-schema.md](database-schema.md).

Every table of the domain schemas. The REST API exposes most of them as a view of the
same name in `public` (listed at the end); write and read through those.

| Schema | Tables | Holds |
|---|---:|---|
| [`shared`](#shared) | 39 | Sites, scenarios and forest states, taxa, campaigns, events, processes, jobs, audit |
| [`trees`](#trees) | 35 | Trees per forest state, stems, observations, SILVA output, tree structure, morphology lookups |
| [`sensor`](#sensor) | 5 | Sensors, their time series, units, sensor-tree links |
| [`environments`](#environments) | 1 | Climate and soil per location, scenario and period |
| [`point_clouds`](#point_clouds) | 3 | Point clouds and scanners |
| [`imagery`](#imagery) | 4 | Images |
| [`forest_floor`](#forest_floor) | 3 | Plot-level dead wood and ground vegetation surveys |
| [`biodiversity`](#biodiversity) | 1 | Site checklists of recorded taxa (GBIF, Natura 2000) |
| [`management`](#management) | 8 | Planning areas, planning variants (plans), drawn features, tree marks, plan locks |
| [`field`](#field) | 1 | Field surveys uploaded from QField, merged into trees by a trigger |

## shared

Sites, scenarios and forest states, taxa, campaigns, events, processes, jobs, audit

[`account_events`](#sharedaccount_events) · [`attribute_provenance`](#sharedattribute_provenance) · [`audit_log`](#sharedaudit_log) · [`audit_log_environments`](#sharedaudit_log_environments) · [`audit_log_management`](#sharedaudit_log_management) · [`audit_log_phenology_observations`](#sharedaudit_log_phenology_observations) · [`audit_log_point_clouds`](#sharedaudit_log_point_clouds) · [`audit_log_stems`](#sharedaudit_log_stems) · [`audit_log_trees`](#sharedaudit_log_trees) · [`campaigns`](#sharedcampaigns) · [`climate_pathways`](#sharedclimate_pathways) · [`climate_zones`](#sharedclimate_zones) · [`disturbance_events`](#shareddisturbance_events) · [`disturbance_events_trees`](#shareddisturbance_events_trees) · [`inclusion_rules`](#sharedinclusion_rules) · [`locations`](#sharedlocations) · [`lookup_registry`](#sharedlookup_registry) · [`management_events`](#sharedmanagement_events) · [`management_events_trees`](#sharedmanagement_events_trees) · [`management_regimes`](#sharedmanagement_regimes) · [`plots`](#sharedplots) · [`process_metrics`](#sharedprocess_metrics) · [`process_parameters`](#sharedprocess_parameters) · [`process_parameters_environments`](#sharedprocess_parameters_environments) · [`process_parameters_point_clouds`](#sharedprocess_parameters_point_clouds) · [`process_parameters_stems`](#sharedprocess_parameters_stems) · [`process_parameters_trees`](#sharedprocess_parameters_trees) · [`processes`](#sharedprocesses) · [`processing_jobs`](#sharedprocessing_jobs) · [`sampling_designs`](#sharedsampling_designs) · [`scenarios`](#sharedscenarios) · [`soil_map_units`](#sharedsoil_map_units) · [`soil_types`](#sharedsoil_types) · [`strata`](#sharedstrata) · [`taxa`](#sharedtaxa) · [`team_members`](#sharedteam_members) · [`teams`](#sharedteams) · [`variant_types`](#sharedvariant_types) · [`variants`](#sharedvariants)

### shared.account_events

Account creations, role changes and password resets made through public.create_account / set_account_role / reset_account_password. Written only by those functions; curators and admins can read it.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `account_event_id` | bigint |  | identity |  |  |
| `occurred_at` | timestamp with time zone |  | `now()` |  |  |
| `actor_id` | uuid | yes |  |  |  |
| `actor_email` | text | yes |  |  |  |
| `target_email` | text |  |  |  |  |
| `action` | text |  |  |  |  |
| `old_role` | text | yes |  |  |  |
| `new_role` | text | yes |  |  |  |
| `team_id` | integer | yes |  |  |  |

Constraints: `CHECK ((action = ANY (ARRAY['create'::text, 'set_role'::text, 'reset_password'::text, 'team_add'::text, 'team_remove'::text])))`; primary key (account_event_id).

### shared.attribute_provenance

Where each value in a shared.locations column came from: one row per (location, column), replaced when the value is refreshed. Written by public.set_location_attributes in the same transaction as the value itself, so an attribute cannot be updated without saying what produced it.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `attribute_provenance_id` | integer |  | serial |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `column_name` | character varying(64) |  |  |  | Name of the shared.locations column this row describes. Not FK-checkable; the allowed set is enforced by public.set_location_attributes, which is the only writer. |
| `process_id` | integer |  |  | `shared.processes.process_id` | shared.processes row for the source -- its name, version, licence and citation. NOT NULL: an acquired value with no registered source is exactly what this table exists to prevent. |
| `fetched_at` | timestamp with time zone |  | `now()` |  | When the value was retrieved from the source, which is not the same as when the source published it (shared.processes.publication_date) nor when the row was written. |
| `source_uri` | text | yes |  |  | Direct reference to the fetched artefact -- API request URL, DOI, or file identifier -- so a value can be traced to one retrieval, not just to a dataset. |
| `license` | character varying(100) | yes |  |  | Licence of the source value, e.g. CC-BY-4.0, Copernicus. Carried per value because this database is published and the attribution requirements travel with the data. |

Constraints: primary key (attribute_provenance_id); unique (location_id, column_name).

### shared.audit_log

Field-level change tracking with user attribution (linked via junction tables)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `audit_log_id` | bigint |  | serial |  |  |
| `field_name` | character varying(200) |  |  |  | Name of the field that was changed |
| `old_value` | text | yes |  |  | Previous value (stored as JSON text) |
| `new_value` | text | yes |  |  | New value (stored as JSON text) |
| `change_reason` | text | yes |  |  |  |
| `user_id` | character varying(200) | yes |  |  |  |
| `timestamp` | timestamp with time zone | yes | `now()` |  |  |
| `change_type` | character varying(50) | yes |  |  |  |
| `ip_address` | inet | yes |  |  |  |
| `user_agent` | text | yes |  |  |  |

Constraints: `CHECK (((change_type)::text = ANY (ARRAY[('field_update'::character varying)::text, ('bulk_update'::character varying)::text, ('revert'::character varying)::text, ('insert'::character varying)::text, ('delete'::character varying)::text])))`; primary key (audit_log_id).

### shared.audit_log_environments

Links audit log entries to environment records

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `audit_log_id` | bigint |  |  | `shared.audit_log.audit_log_id` (cascade) |  |
| `environment_id` | integer |  |  | `environments.environments.environment_id` (cascade) |  |

Constraints: primary key (audit_log_id, environment_id).

### shared.audit_log_management

Links shared.audit_log rows written by shared.audit_row_trigger() to the planning row they describe. record_key holds the primary key column(s) named in the trigger arguments, joined by "/".

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `audit_log_id` | bigint |  |  | `shared.audit_log.audit_log_id` (cascade) |  |
| `table_name` | text |  |  |  |  |
| `record_key` | text |  |  |  |  |
| `plan_id` | integer | yes |  |  |  |
| `area_id` | integer | yes |  |  |  |

Constraints: primary key (audit_log_id).

### shared.audit_log_phenology_observations

Links audit log entries to phenology observation records

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `audit_log_id` | bigint |  |  | `shared.audit_log.audit_log_id` (cascade) |  |
| `phenology_observation_id` | integer |  |  | `trees.phenology_observations.phenology_observation_id` (cascade) |  |

Constraints: primary key (audit_log_id, phenology_observation_id).

### shared.audit_log_point_clouds

Links audit log entries to point cloud records

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `audit_log_id` | bigint |  |  | `shared.audit_log.audit_log_id` (cascade) |  |
| `point_cloud_id` | integer |  |  | `point_clouds.point_clouds.point_cloud_id` (cascade) |  |

Constraints: primary key (audit_log_id, point_cloud_id).

### shared.audit_log_stems

Links audit log entries to individual stems

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `audit_log_id` | bigint |  |  | `shared.audit_log.audit_log_id` (cascade) |  |
| `stem_id` | integer |  |  | `trees.stems.stem_id` (cascade) |  |

Constraints: primary key (audit_log_id, stem_id).

### shared.audit_log_trees

Links audit log entries to tree records

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `audit_log_id` | bigint |  |  | `shared.audit_log.audit_log_id` (cascade) |  |
| `tree_id` | integer |  |  | `trees.trees.tree_id` (cascade) |  |

Constraints: primary key (audit_log_id, tree_id).

### shared.campaigns

Data collection campaigns (LiDAR flights, field inventories, sensor deployments)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `campaign_id` | integer |  | serial |  |  |
| `campaign_name` | character varying(200) |  |  |  |  |
| `campaign_type` | character varying(50) |  |  |  | Type of data collection campaign: field_inventory, lidar_flight (airborne laser scanning), drone_survey (UAV, incl. ULS), laser_scan (ground-based TLS or MLS), sensor_deployment, manual_update. |
| `location_id` | integer | yes |  | `shared.locations.location_id` (set null) |  |
| `start_date` | date |  |  |  |  |
| `end_date` | date | yes |  |  |  |
| `description` | text | yes |  |  |  |
| `methodology` | text | yes |  |  | Description of data collection methodology used |
| `equipment` | text | yes |  |  | Equipment used (e.g., scanner model, measurement tools) |
| `personnel` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |
| `owner_team_id` | integer | yes |  | `shared.teams.team_id` | Team that owns the dataset. Its members see the campaign at every access level and during an embargo. Required for access_level team. |
| `licence` | character varying(100) |  |  |  | Licence of the dataset, preferably an SPDX identifier (CC-BY-4.0, CC0-1.0, ...) or "all rights reserved". Required. |
| `access_level` | character varying(20) |  | `'public'::character varying` |  | Who may read the campaign's rows: public (everyone), campus (university network incl. VPN, and any signed-in account), registered (any signed-in account), team (members of owner_team_id). Curators and admins see all. |
| `embargo_until` | date | yes |  |  | Until this date only the owning team, curators and admins see the campaign's rows, whatever the access level. NULL = no embargo. |
| `citation` | text | yes |  |  | How to cite the dataset. |
| `doi` | character varying(255) | yes |  |  | DOI of the dataset, if published (e.g. 10.5281/zenodo.123). |

Constraints: `CHECK (((access_level)::text = ANY ((ARRAY['public'::character varying, 'campus'::character varying, 'registered'::character varying, 'team'::character varying])::text[])))`; `CHECK ((((access_level)::text <> 'team'::text) OR (owner_team_id IS NOT NULL)))`; `CHECK ((btrim((licence)::text) <> ''::text))`; `CHECK (((campaign_type)::text = ANY (ARRAY['lidar_flight'::text, 'field_inventory'::text, 'sensor_deployment'::text, 'drone_survey'::text, 'manual_update'::text, 'laser_scan'::text])))`; `CHECK (((end_date IS NULL) OR (end_date >= start_date)))`; primary key (campaign_id); unique (campaign_name).

### shared.climate_pathways

Climate axis of a scenario. Pathway 0 (historical) is the observed 1981-2010 climatology held constant; the others are the CMIP6 SSPs the open-data connector acquires (CHELSA temperature/precipitation, SSP CO2). Names are single tokens because they are the suffix of a scenario name.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `climate_pathway_id` | smallint |  |  |  |  |
| `climate_pathway_name` | character varying(50) |  |  |  |  |
| `label` | character varying(50) | yes |  |  |  |
| `description` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |

Constraints: `CHECK (((climate_pathway_id >= 0) AND (climate_pathway_id <= 9)))`; `CHECK (((climate_pathway_name)::text ~ '^[a-z][a-z0-9]*$'::text))`; primary key (climate_pathway_id); unique (climate_pathway_name).

### shared.climate_zones

Köppen climate classification zones

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `climate_zone_id` | integer |  | serial |  |  |
| `climate_zone_name` | character varying(10) |  |  |  | Köppen climate classification code (e.g., Cfb, Dfb, ET, EF, BWh) |
| `description` | text | yes |  |  |  |

Constraints: `CHECK (((climate_zone_name)::text ~ '^[A-Z][A-Za-z]{0,3}$'::text))`; primary key (climate_zone_id); unique (climate_zone_name).

### shared.disturbance_events

Natural disturbance events affecting forest areas (storms, fire, insects, etc.)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `disturbance_event_id` | integer |  | serial |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `plot_id` | integer | yes |  | `shared.plots.plot_id` (set null) |  |
| `disturbance_type` | character varying(50) |  |  |  | Type of natural disturbance |
| `event_date` | date |  |  |  |  |
| `end_date` | date | yes |  |  |  |
| `severity` | character varying(20) | yes |  |  | Disturbance severity level |
| `affected_area_m2` | numeric(12,2) | yes |  |  | Estimated area affected in m² |
| `description` | text | yes |  |  |  |
| `notes` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK ((affected_area_m2 > (0)::numeric))`; `CHECK (((disturbance_type)::text = ANY (ARRAY[('storm'::character varying)::text, ('fire'::character varying)::text, ('insect'::character varying)::text, ('drought'::character varying)::text, ('disease'::character varying)::text, ('flood'::character varying)::text, ('frost'::character varying)::text, ('snow_damage'::character varying)::text, ('landslide'::character varying)::text, ('other'::character varying)::text])))`; `CHECK (((end_date IS NULL) OR (end_date >= event_date)))`; `CHECK (((severity)::text = ANY (ARRAY[('low'::character varying)::text, ('moderate'::character varying)::text, ('high'::character varying)::text, ('severe'::character varying)::text])))`; primary key (disturbance_event_id).

### shared.disturbance_events_trees

Links disturbance events to affected individual trees with damage assessment

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `disturbance_event_id` | integer |  |  | `shared.disturbance_events.disturbance_event_id` (cascade) |  |
| `tree_id` | integer |  |  | `trees.trees.tree_id` (cascade) |  |
| `damage_level` | character varying(50) | yes |  |  | Level of damage to individual tree |
| `notes` | text | yes |  |  |  |

Constraints: `CHECK (((damage_level)::text = ANY (ARRAY[('none'::character varying)::text, ('light'::character varying)::text, ('moderate'::character varying)::text, ('severe'::character varying)::text, ('destroyed'::character varying)::text])))`; primary key (disturbance_event_id, tree_id).

### shared.inclusion_rules

Which trees a plot of this design records, by DBH range: within a fixed radius (one rule = fixed-radius plot, several = nested circles) or by angle count with a basal-area factor. Ranges of one design must not overlap. A design without rules uses each plot's own area (shared.plots.area_m2) as the inclusion area.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `inclusion_rule_id` | integer |  | serial |  |  |
| `sampling_design_id` | integer |  |  | `shared.sampling_designs.sampling_design_id` (cascade) |  |
| `min_dbh_cm` | numeric(6,2) |  | `0` |  | Lower DBH bound of the rule, inclusive. |
| `max_dbh_cm` | numeric(6,2) | yes |  |  | Upper DBH bound of the rule, exclusive. NULL = no upper bound. |
| `rule_type` | character varying(20) |  |  |  |  |
| `radius_m` | numeric(7,3) | yes |  |  | Horizontal plot radius for fixed_radius rules. |
| `basal_area_factor_m2ha` | numeric(7,3) | yes |  |  | Basal-area factor (m²/ha per counted tree) for angle_count rules, e.g. 4 in the German national inventory. |
| `description` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK ((basal_area_factor_m2ha > (0)::numeric))`; `CHECK (((max_dbh_cm IS NULL) OR (max_dbh_cm > min_dbh_cm)))`; `CHECK ((min_dbh_cm >= (0)::numeric))`; `CHECK ((radius_m > (0)::numeric))`; `CHECK (((rule_type)::text = ANY ((ARRAY['fixed_radius'::character varying, 'angle_count'::character varying])::text[])))`; `CHECK (((((rule_type)::text = 'fixed_radius'::text) AND (radius_m IS NOT NULL) AND (basal_area_factor_m2ha IS NULL)) OR (((rule_type)::text = 'angle_count'::text) AND (basal_area_factor_m2ha IS NOT NULL) AND (radius_m IS NULL))))`; primary key (inclusion_rule_id).

### shared.locations

Forest plot locations with spatial boundaries and environmental context

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `location_id` | integer |  | serial |  |  |
| `location_name` | character varying(200) |  |  |  |  |
| `boundary` | geometry(Polygon,4326) | yes |  |  | PostGIS polygon defining plot boundaries in WGS84 |
| `center_point` | geometry(Point,4326) | yes |  |  | PostGIS point for plot center in WGS84 |
| `description` | text | yes |  |  |  |
| `elevation_m` | numeric(8,2) | yes |  |  |  |
| `slope_deg` | numeric(5,2) | yes |  |  |  |
| `aspect` | character varying(3) | yes |  |  |  |
| `soil_type_id` | integer | yes |  | `shared.soil_types.soil_type_id` |  |
| `climate_zone_id` | integer | yes |  | `shared.climate_zones.climate_zone_id` |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |
| `forest_growth_region` | character varying(16) | yes |  |  | German forest growth region code (Wuchsgebiet.Wuchsbezirk), e.g. '99.73.11'. Keys SILVA/silvaR's internal climate table, which supplies temperature, precipitation and vegetation-period length for the site. Derived once by point-in-polygon against the Thuenen Wuchsbezirke 2020 layer; see silva-connector/docs/site-conditions.md for provenance. |
| `soil_moistness` | smallint | yes |  |  | SILVA soil moisture class, 1-9 (1 = very dry, 5 = fresh, 9 = very wet). Not derivable from soil_type_id: shared.soil_types holds USDA soil orders (Alfisol, Spodosol, ...), which describe pedogenesis rather than water supply. Requires a site survey value. |
| `soil_nutrient_supply` | smallint | yes |  |  | SILVA soil nutrient supply class, 1-5 (1 = very low, 5 = very high). Like soil_moistness, independent of the USDA order in soil_type_id and requires a site survey value. |
| `crs_epsg` | integer | yes |  |  | Declared internal projected CRS of the site as an EPSG code (e.g. 32632 = WGS 84 / UTM zone 32N). The one frame in which per-site planimetric work (engine placement, terrain, distances) is done; every input in another frame is transformed on ingestion and its source frame retained on the record (trees.trees.source_crs / position_original). Geometry columns stay EPSG:4326. Seeded from data/lookups/locations.csv. |
| `soil_map_unit_id` | integer | yes |  | `shared.soil_map_units.soil_map_unit_id` (set null) | Soil map unit at the location's center_point (shared.soil_map_units), set by open-data-connector `open-data soil-unit`. |

Constraints: `CHECK (((aspect)::text = ANY (ARRAY[('N'::character varying)::text, ('NE'::character varying)::text, ('E'::character varying)::text, ('SE'::character varying)::text, ('S'::character varying)::text, ('SW'::character varying)::text, ('W'::character varying)::text, ('NW'::character varying)::text])))`; `CHECK (((crs_epsg IS NULL) OR ((crs_epsg >= 1024) AND (crs_epsg <= 32767))))`; `CHECK (((slope_deg >= (0)::numeric) AND (slope_deg <= (90)::numeric)))`; `CHECK (((soil_moistness IS NULL) OR ((soil_moistness >= 1) AND (soil_moistness <= 9))))`; `CHECK (((soil_nutrient_supply IS NULL) OR ((soil_nutrient_supply >= 1) AND (soil_nutrient_supply <= 5))))`; primary key (location_id); unique (location_name).

### shared.lookup_registry

Drives shared.refresh_lookup. csv_columns lists the TARGET column for each CSV column, in file order -- the CSV header is ignored, so a header whose spelling predates a column rename does not silently misload. natural_key is the column the upsert conflicts on.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `logical_key` | text |  |  |  |  |
| `schema_name` | text |  |  |  |  |
| `table_name` | text |  |  |  |  |
| `csv_file` | text |  |  |  |  |
| `csv_columns` | text[] |  |  |  | Target column per CSV column, in file order. Length must equal the CSV's column count; the loader asserts this rather than trusting it. |
| `natural_key` | text |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: primary key (logical_key).

### shared.management_events

Forest management activities (thinning, planting, harvesting, etc.)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `management_event_id` | integer |  | serial |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `plot_id` | integer | yes |  | `shared.plots.plot_id` (set null) |  |
| `event_type` | character varying(50) |  |  |  | Type of management activity |
| `event_date` | date |  |  |  |  |
| `end_date` | date | yes |  |  |  |
| `description` | text | yes |  |  |  |
| `affected_area_m2` | numeric(12,2) | yes |  |  | Area affected by the management activity in m² |
| `performed_by` | character varying(200) | yes |  |  |  |
| `notes` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK ((affected_area_m2 > (0)::numeric))`; `CHECK (((end_date IS NULL) OR (end_date >= event_date)))`; `CHECK (((event_type)::text = ANY (ARRAY[('thinning'::character varying)::text, ('planting'::character varying)::text, ('harvesting'::character varying)::text, ('pruning'::character varying)::text, ('fertilization'::character varying)::text, ('prescribed_burn'::character varying)::text, ('salvage_logging'::character varying)::text, ('site_preparation'::character varying)::text, ('other'::character varying)::text])))`; primary key (management_event_id).

### shared.management_events_trees

Links management events to the individual trees they affected.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `management_event_id` | integer |  |  | `shared.management_events.management_event_id` (cascade) |  |
| `tree_id` | integer |  |  | `trees.trees.tree_id` (cascade) |  |
| `harvest_cause` | character varying(50) | yes |  |  | Why the tree was removed: planned (regular management), windthrow, biotic, skid_road. NULL for events that do not remove the tree. |
| `plan_id` | integer | yes |  | `management.plans.plan_id` (set null) | The plan the removal was planned in, if any. |
| `notes` | text | yes |  |  |  |

Constraints: `CHECK (((harvest_cause)::text = ANY ((ARRAY['planned'::character varying, 'windthrow'::character varying, 'biotic'::character varying, 'skid_road'::character varying])::text[])))`; primary key (management_event_id, tree_id).

### shared.management_regimes

Management axis of a scenario. Small integer id + snake_case name, so Unreal can sort on the number and label with the text. Regime 0 (none) marks scenarios that hold acquired data only, never trees.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `management_regime_id` | smallint |  |  |  |  |
| `management_regime_name` | character varying(100) |  |  |  |  |
| `description` | text | yes |  |  |  |
| `silva_rules` | jsonb | yes |  |  | silvaR thinning preset: {"removal_method","max_removal_fraction","rules":[{species, thinning_type, guide_curve, metric, intervention, crop_trees_per_ha, n_competitors, target_dbh_cm, target_probability}]}. Species by scientific name or "all". NULL = no management. silva-connector turns this into silva_thinning_regime(). |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |

Constraints: `CHECK (((management_regime_id >= 0) AND (management_regime_id <= 99)))`; `CHECK (((management_regime_name)::text ~ '^[a-z][a-z0-9]*(_[a-z0-9]+)*$'::text))`; primary key (management_regime_id); unique (management_regime_name).

### shared.plots

Sub-plot divisions within locations for detailed research grids

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `plot_id` | integer |  | serial |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `plot_name` | character varying(200) |  |  |  | Plot identifier, unique within a location |
| `plot_number` | integer | yes |  |  | Numeric plot identifier for ordering |
| `area_m2` | numeric(12,2) | yes |  |  | Plot area in square metres: the inclusion area of every tree when the design has no inclusion rules (census or fixed-area plot). A plot without an area inherits the nearest enclosing plot's (parent_plot_id). Horizontal area; area_source says where it comes from. |
| `boundary` | geometry(Polygon,4326) | yes |  |  | PostGIS polygon defining plot boundaries in WGS84 |
| `center_point` | geometry(Point,4326) | yes |  |  |  |
| `description` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |
| `sampling_design_id` | integer | yes |  | `shared.sampling_designs.sampling_design_id` (set null) | Sampling design (protocol) this plot was laid out and measured under. NULL = none recorded. |
| `stratum_id` | integer | yes |  |  | Stratum of a stratified design; must belong to sampling_design_id. |
| `parent_plot_id` | integer | yes |  | `shared.plots.plot_id` (set null) | Enclosing sample unit: a plot's cluster, or a subplot's plot. NULL = top level. |
| `sampling_weight` | numeric(12,6) |  | `1` |  | Sampling weight of this unit for the estimator (Open Foris Arena's weight); 1 = equal weight. Not part of the expansion factor. |
| `area_source` | character varying(20) | yes |  |  | Where area_m2 comes from: surveyed (measured boundary) \| nominal (protocol size) \| convex_hull (hull of the stem positions, as silva-connector derives stand area). |

Constraints: `CHECK ((area_m2 > (0)::numeric))`; `CHECK (((area_source)::text = ANY ((ARRAY['surveyed'::character varying, 'nominal'::character varying, 'convex_hull'::character varying])::text[])))`; `CHECK (((parent_plot_id IS NULL) OR (parent_plot_id <> plot_id)))`; `CHECK ((sampling_weight > (0)::numeric))`; primary key (plot_id); unique (location_id, plot_name).

### shared.process_metrics

Published performance metrics for processes

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `process_metric_id` | integer |  | serial |  |  |
| `process_id` | integer |  |  | `shared.processes.process_id` (cascade) |  |
| `metric_name` | character varying(200) |  |  |  |  |
| `metric_value` | numeric(10,6) | yes |  |  |  |
| `source` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |

Constraints: `CHECK (((metric_name)::text = ANY (ARRAY[('accuracy'::character varying)::text, ('precision'::character varying)::text, ('recall'::character varying)::text, ('f1_score'::character varying)::text, ('rmse'::character varying)::text, ('mae'::character varying)::text, ('r_squared'::character varying)::text])))`; primary key (process_metric_id).

### shared.process_parameters

Process parameters used for variants (linked via junction tables)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `process_parameter_id` | integer |  | serial |  |  |
| `parameter_name` | character varying(200) |  |  |  |  |
| `parameter_value` | text |  |  |  | Parameter value as text (cast based on data_type) |
| `data_type` | character varying(50) | yes |  |  |  |
| `description` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |

Constraints: `CHECK (((data_type)::text = ANY (ARRAY[('float'::character varying)::text, ('int'::character varying)::text, ('string'::character varying)::text, ('boolean'::character varying)::text, ('json'::character varying)::text])))`; primary key (process_parameter_id).

### shared.process_parameters_environments

Links process parameters to environment records

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `process_parameter_id` | integer |  |  | `shared.process_parameters.process_parameter_id` (cascade) |  |
| `environment_id` | integer |  |  | `environments.environments.environment_id` (cascade) |  |

Constraints: primary key (process_parameter_id, environment_id).

### shared.process_parameters_point_clouds

Links process parameters to point cloud records

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `process_parameter_id` | integer |  |  | `shared.process_parameters.process_parameter_id` (cascade) |  |
| `point_cloud_id` | integer |  |  | `point_clouds.point_clouds.point_cloud_id` (cascade) |  |

Constraints: primary key (process_parameter_id, point_cloud_id).

### shared.process_parameters_stems

Links process parameters to individual stems

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `process_parameter_id` | integer |  |  | `shared.process_parameters.process_parameter_id` (cascade) |  |
| `stem_id` | integer |  |  | `trees.stems.stem_id` (cascade) |  |

Constraints: primary key (process_parameter_id, stem_id).

### shared.process_parameters_trees

Links process parameters to tree records

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `process_parameter_id` | integer |  |  | `shared.process_parameters.process_parameter_id` (cascade) |  |
| `tree_id` | integer |  |  | `trees.trees.tree_id` (cascade) |  |

Constraints: primary key (process_parameter_id, tree_id).

### shared.processes

Processing algorithms and methods with versioning and academic attribution

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `process_id` | integer |  | serial |  |  |
| `process_name` | character varying(200) |  |  |  | Process name (e.g., LiDAR_Segmentation, Tree_Detection, Growth_Simulation) |
| `algorithm_name` | character varying(200) | yes |  |  | Algorithm used (e.g., RandomForest, DeepLearning, RulesBased) |
| `version` | character varying(50) | yes |  |  |  |
| `description` | text | yes |  |  |  |
| `author` | character varying(200) | yes |  |  |  |
| `publication_date` | date | yes |  |  |  |
| `citation` | text | yes |  |  |  |
| `category` | character varying(100) | yes |  |  | What kind of step this is. `acquisition` (added 2026-09-02) is a fetch from an external system -- Aquarius, ERA5, SoilGrids -- as opposed to a computation over data already held. |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `param_schema` | jsonb | yes |  |  | JSON Schema for the workflow's run_params. Properties marked "readOnly": true are recorded by the run rather than offered by the job menu -- web/jobs skips them when building its form, and emit_ro_crate includes them in the reproducibility record. Every key a run writes into run_params must be declared here; tests/automated/e2e/provenance/test_ro_crate.py asserts it. |
| `workflow_key` | character varying(50) | yes |  |  | Short machine name of a runnable workflow -- the string request_job() takes and the runner matches against its local workflows.toml. NULL means the row is provenance only: it records what produced some data and cannot be requested. UNIQUE, so exactly one row (one version) is runnable per workflow; on a version bump the key is moved to the new row, not copied. |

Constraints: `CHECK (((category)::text = ANY (ARRAY['detection'::text, 'classification'::text, 'simulation'::text, 'analysis'::text, 'aggregation'::text, 'acquisition'::text])))`; `CHECK (((param_schema IS NULL) OR (jsonb_typeof(param_schema) = 'object'::text)))`; `CHECK (((workflow_key IS NULL) OR (param_schema IS NOT NULL)))`; primary key (process_id); unique (process_name, version); unique (workflow_key).

### shared.processing_jobs

Tracks external processing jobs and compute workflows

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `processing_job_id` | integer |  | serial |  |  |
| `external_job_id` | character varying(200) | yes |  |  | Idempotency key supplied by the caller. Already UNIQUE, and adopted as the deduplication key: enqueueing the same key twice yields one job, so a repeated request from VR or a double-clicked button cannot start the same run twice. NULL for jobs that do not need deduplication. |
| `workflow_name` | character varying(200) |  |  |  |  |
| `workflow_version` | character varying(50) | yes |  |  |  |
| `status` | character varying(50) |  | `'pending'::character varying` |  | Job status: pending, running, completed, failed |
| `submitted_at` | timestamp with time zone |  | `now()` |  |  |
| `completed_at` | timestamp with time zone | yes |  |  |  |
| `input_data` | jsonb | yes |  |  | JSON representation of input parameters and data references |
| `output_data` | jsonb | yes |  |  | JSON representation of output data references and results |
| `error_message` | text | yes |  |  |  |
| `submitted_by` | character varying(200) | yes |  |  |  |
| `started_at` | timestamp with time zone | yes |  |  | When a runner claimed the job and began executing it. NULL while pending. |
| `claimed_by` | character varying(200) | yes |  |  | Identity of the runner instance holding the job (host and process), so `runner reap` can tell a live claim from an abandoned one. |
| `attempts` | integer |  | `0` |  | How many times the job has been claimed. Incremented on claim, so an abandoned job that is reaped and re-queued is not retried forever. |
| `max_attempts` | integer |  | `1` |  | Claim budget. DEFAULT 1 = no automatic retry, which is the v1 policy: these workflows fail for parameter reasons far more often than transient ones. |
| `next_attempt_at` | timestamp with time zone | yes |  |  | Earliest time a runner may claim the job. NULL means immediately. Set by `runner reap` to hold a recovered job back. |

Constraints: `CHECK (((attempts >= 0) AND (max_attempts >= 1)))`; `CHECK (((completed_at IS NULL) OR (completed_at >= submitted_at)))`; `CHECK (((started_at IS NULL) OR (started_at >= submitted_at)))`; `CHECK (((status)::text = ANY (ARRAY[('pending'::character varying)::text, ('running'::character varying)::text, ('completed'::character varying)::text, ('failed'::character varying)::text])))`; primary key (processing_job_id); unique (external_job_id).

### shared.sampling_designs

One inventory protocol: how plots were chosen (strategy), which field manual and version, at which height DBH is measured and from which DBH trees are recorded. Plots point here; inclusion rules and strata hang off it. strategy = census means every tree of the plot area was recorded.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `sampling_design_id` | integer |  | serial |  |  |
| `design_name` | character varying(200) |  |  |  |  |
| `strategy` | character varying(30) |  |  |  | How the sample units were chosen: census \| simple_random \| systematic \| stratified_random \| stratified_systematic \| two_phase (Open Foris Arena's strategies plus census). |
| `protocol_name` | character varying(200) | yes |  |  | Field manual or inventory protocol the data was measured under, e.g. BWI 2022 Aufnahmeanweisung. |
| `protocol_version` | character varying(50) | yes |  |  |  |
| `dbh_measuring_height_m` | numeric(4,2) |  | `1.3` |  | Height above ground at which DBH is measured under this protocol (1.3 m in Europe, 1.37 m in the US). trees.stems.dbh_measuring_height_m overrides it per stem. |
| `min_dbh_cm` | numeric(6,2) | yes |  |  | Smallest DBH recorded under this protocol. Trees below it get no expansion factor. NULL = no threshold. |
| `reporting_area_ha` | numeric(14,4) | yes |  |  | Area of the population the sample represents (the inventory area), for totals. NULL = per-hectare results only. |
| `description` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK ((dbh_measuring_height_m > (0)::numeric))`; `CHECK ((min_dbh_cm >= (0)::numeric))`; `CHECK ((reporting_area_ha > (0)::numeric))`; `CHECK (((strategy)::text = ANY ((ARRAY['census'::character varying, 'simple_random'::character varying, 'systematic'::character varying, 'stratified_random'::character varying, 'stratified_systematic'::character varying, 'two_phase'::character varying])::text[])))`; primary key (sampling_design_id); unique (design_name).

### shared.scenarios

One scenario per (location, management regime, climate pathway). scenario_code = regime*10 + pathway is the numeric key, scenario_name the text one; the name follows <pathway> | <regime> | <regime>_<pathway> and the axes are derived from it on insert when not given. Regime 0 scenarios hold acquired data only; the rest own a baseline and a variant timeline (Location -> Scenario -> Variant).

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `scenario_id` | integer |  | serial |  |  |
| `scenario_name` | character varying(200) |  |  |  |  |
| `description` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) | The site this management regime belongs to — top of the Location -> Scenario -> Variant hierarchy. |
| `management_regime_id` | smallint |  |  | `shared.management_regimes.management_regime_id` | Management axis -> shared.management_regimes. Filled from scenario_name by trigger when omitted (grammar: <pathway> \| <regime> \| <regime>_<pathway>). |
| `climate_pathway_id` | smallint |  |  | `shared.climate_pathways.climate_pathway_id` | Climate axis -> shared.climate_pathways. 0 = historical. Filled from scenario_name by trigger when omitted. |
| `scenario_code` | integer | yes | generated: `((management_regime_id * 10) + climate_pathway_id)` |  | management_regime_id * 10 + climate_pathway_id, generated. The sort key Unreal uses: tens digit = regime, units digit = pathway. natural_growth = 10, crop_tree_thinning_ssp585 = 23, a bare ssp370 climate bucket = 2. |

Constraints: primary key (scenario_id); unique (location_id, management_regime_id, climate_pathway_id); unique (location_id, scenario_name); unique (scenario_id, location_id).

### shared.soil_map_units

Soil map units with their described properties, one row per source x unit; shared.locations.soil_map_unit_id points here. lgrb_bk50: BK50 Baden-Wuerttemberg (LGRB), dl-de/by-2-0, attribution "Datenquelle: Regierungspraesidium Freiburg - LGRB, https://www.lgrb-bw.de". Ranges, because a map unit is a mix of soils.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `soil_map_unit_id` | integer |  | serial |  |  |
| `source` | character varying(20) |  |  |  |  |
| `unit_code` | character varying(20) |  |  |  | Map unit code in the source (BK50 Kartiereinheit, e.g. b132). |
| `legend_text` | text |  |  |  | Legend text of the unit, as in the source (German). |
| `sheet_url` | text | yes |  |  | Unit description sheet the values were read from. |
| `sheet_date` | date | yes |  |  | Date printed on the sheet. |
| `soil_types` | text | yes |  |  |  |
| `parent_material` | text | yes |  |  |  |
| `rooting_depth` | text | yes |  |  | Gruendigkeit: soil depth and rootability, as in the source. |
| `forest_humus_form` | text | yes |  |  | Waldhumusform (forest humus form), as in the source. |
| `soil_reaction_forest` | text | yes |  |  | Bodenreaktion under forest (soil acidity class), as in the source. |
| `field_capacity_text` | text | yes |  |  |  |
| `field_capacity_min_mm` | numeric(6,1) | yes |  |  | Feldkapazitaet (field capacity) to 10 dm, lower bound in mm. |
| `field_capacity_max_mm` | numeric(6,1) | yes |  |  |  |
| `available_water_text` | text | yes |  |  |  |
| `available_water_min_mm` | numeric(6,1) | yes |  |  | Nutzbare Feldkapazitaet (plant-available water capacity) to 10 dm, lower bound in mm. |
| `available_water_max_mm` | numeric(6,1) | yes |  |  | Nutzbare Feldkapazitaet to 10 dm, upper bound in mm. |
| `air_capacity_text` | text | yes |  |  |  |
| `permeability_text` | text | yes |  |  |  |
| `sorption_capacity_text` | text | yes |  |  |  |
| `sorption_capacity_min` | numeric(7,1) | yes |  |  | Sorptionskapazitaet (potential cation exchange capacity) to 10 dm, lower bound in mol/z per m2. |
| `sorption_capacity_max` | numeric(7,1) | yes |  |  |  |
| `process_id` | integer |  |  | `shared.processes.process_id` |  |
| `fetched_at` | date |  | `CURRENT_DATE` |  |  |

Constraints: `CHECK (((available_water_min_mm IS NULL) OR (available_water_max_mm IS NULL) OR (available_water_min_mm <= available_water_max_mm)))`; `CHECK (((field_capacity_min_mm IS NULL) OR (field_capacity_max_mm IS NULL) OR (field_capacity_min_mm <= field_capacity_max_mm)))`; `CHECK (((sorption_capacity_min IS NULL) OR (sorption_capacity_max IS NULL) OR (sorption_capacity_min <= sorption_capacity_max)))`; `CHECK (((source)::text = 'lgrb_bk50'::text))`; primary key (soil_map_unit_id); unique (source, unit_code).

### shared.soil_types

USDA soil classification reference table

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `soil_type_id` | integer |  | serial |  |  |
| `soil_type_name` | character varying(100) |  |  |  | USDA soil classification type |
| `description` | text | yes |  |  |  |

Constraints: `CHECK (((soil_type_name)::text = ANY (ARRAY[('Alfisol'::character varying)::text, ('Andisol'::character varying)::text, ('Aridisol'::character varying)::text, ('Entisol'::character varying)::text, ('Gelisol'::character varying)::text, ('Histosol'::character varying)::text, ('Inceptisol'::character varying)::text, ('Mollisol'::character varying)::text, ('Oxisol'::character varying)::text, ('Spodosol'::character varying)::text, ('Ultisol'::character varying)::text, ('Vertisol'::character varying)::text])))`; primary key (soil_type_id); unique (soil_type_name).

### shared.strata

Strata of a stratified sampling design, with their area. A plot's stratum must belong to the plot's design.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `stratum_id` | integer |  | serial |  |  |
| `sampling_design_id` | integer |  |  | `shared.sampling_designs.sampling_design_id` (cascade) |  |
| `stratum_name` | character varying(200) |  |  |  |  |
| `area_ha` | numeric(14,4) | yes |  |  | Stratum area in hectares; stratified estimators weight by it. |
| `description` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK ((area_ha > (0)::numeric))`; primary key (stratum_id); unique (sampling_design_id, stratum_name); unique (stratum_id, sampling_design_id).

### shared.taxa

Taxa: tree species and any other organism the twin records (species, genus, family or morphospecies), linked to the GBIF backbone. The tree trait columns (max height, max DBH, lifespan, growth rate, shade tolerance, deciduousness, leaf type) apply to trees and are NULL otherwise. Loaded from data/lookups/taxa.csv.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `taxon_id` | integer |  | serial |  |  |
| `common_name` | character varying(200) | yes |  |  |  |
| `scientific_name` | character varying(200) |  |  |  |  |
| `max_height_m` | numeric(6,2) | yes |  |  | Maximum typical height in meters |
| `max_dbh_cm` | numeric(6,2) | yes |  |  | Maximum typical diameter at breast height in centimeters |
| `typical_lifespan_years` | integer | yes |  |  | Typical lifespan in years |
| `growth_rate` | character varying(20) | yes |  |  | Relative growth rate (very_slow, slow, moderate, fast, very_fast) |
| `shade_tolerance` | character varying(20) | yes |  |  | Shade tolerance level (very_low, low, moderate, high, very_high) |
| `is_deciduous` | boolean | yes |  |  | Whether species is deciduous (true) or evergreen (false), NULL if unknown |
| `gbif_key` | integer | yes |  |  |  |
| `gbif_accepted_name` | character varying(200) | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `leaf_type` | character varying(20) | yes |  |  | Leaf habit: needleleaf (conifers, larch included) or broadleaf. Independent of is_deciduous. Matches the Copernicus Dominant Leaf Type classes. |
| `taxon_rank` | character varying(20) | yes |  |  | Rank of the taxon as in the GBIF backbone (species, genus, family, ...). |
| `kingdom` | character varying(60) | yes |  |  | Kingdom (GBIF backbone). |
| `phylum` | character varying(60) | yes |  |  | Phylum (GBIF backbone). |
| `class_name` | character varying(60) | yes |  |  | Class (GBIF backbone); named class_name because class is an SQL keyword in many clients. |
| `order_name` | character varying(60) | yes |  |  | Order (GBIF backbone); named order_name because order is an SQL keyword. |
| `family` | character varying(60) | yes |  |  | Family (GBIF backbone). |
| `genus` | character varying(60) | yes |  |  | Genus (GBIF backbone). |

Constraints: `CHECK (((growth_rate)::text = ANY (ARRAY[('very_slow'::character varying)::text, ('slow'::character varying)::text, ('moderate'::character varying)::text, ('fast'::character varying)::text, ('very_fast'::character varying)::text])))`; `CHECK (((leaf_type)::text = ANY ((ARRAY['needleleaf'::character varying, 'broadleaf'::character varying])::text[])))`; `CHECK (((shade_tolerance)::text = ANY (ARRAY[('very_low'::character varying)::text, ('low'::character varying)::text, ('moderate'::character varying)::text, ('high'::character varying)::text, ('very_high'::character varying)::text])))`; primary key (taxon_id); unique (scientific_name).

### shared.team_members

Who belongs to which team. Written through public.add_team_member / remove_team_member: curators and admins for any team, team curators for their own team (members only).

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `team_id` | integer |  |  | `shared.teams.team_id` (cascade) |  |
| `user_id` | uuid |  |  | `auth.users.id` (cascade) |  |
| `is_team_curator` | boolean |  | `false` |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: primary key (team_id, user_id).

### shared.teams

A group that owns datasets (campaigns). Members see their team's campaigns at every access level and during an embargo; team curators manage the membership.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `team_id` | integer |  | serial |  |  |
| `team_name` | character varying(200) |  |  |  |  |
| `description` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |

Constraints: primary key (team_id); unique (team_name).

### shared.variant_types

Types of data variants (original, processed, simulated, etc.)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `variant_type_id` | integer |  | serial |  |  |
| `variant_type_name` | character varying(100) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: `CHECK (((variant_type_name)::text = ANY ((ARRAY['original'::character varying, 'processed'::character varying, 'manual'::character varying, 'simulated_growth'::character varying, 'user_input'::character varying, 'sensor_derived'::character varying, 'model_output'::character varying, 'repeat_measurement'::character varying, 'post_harvest'::character varying])::text[])))`; primary key (variant_type_id); unique (variant_type_name).

### shared.variants

Forest state snapshots — each row is one time step at one location within one scenario. variant_id groups all trees at that state. Use for UE time-travel switching.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `variant_id` | integer |  | serial |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) | The forest site this variant belongs to — top level of the Location → Scenario → Variant hierarchy |
| `scenario_id` | integer |  |  |  | The scenario (set of assumptions) this variant belongs to |
| `variant_type_id` | integer |  |  | `shared.variant_types.variant_type_id` | Type of data in this variant (original field measurement, simulated growth, etc.) |
| `variant_name` | character varying(200) |  |  |  |  |
| `simulation_year` | integer | yes |  |  | Calendar year this forest state represents |
| `time_delta_yrs` | numeric(8,2) | yes |  |  | Years elapsed from the scenario baseline |
| `sort_order` | integer |  | `0` |  | Display order for time-slider UI in UE (0=earliest) |
| `description` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `parent_variant_id` | integer | yes |  | `shared.variants.variant_id` (set null) | The variant this state developed from (baseline has none). Encodes the timeline/intervention lineage within a scenario. |

Constraints: `CHECK (((simulation_year >= 1900) AND (simulation_year <= 2300)))`; `CHECK ((time_delta_yrs >= (0)::numeric))`; primary key (variant_id); unique (location_id, scenario_id, variant_name); unique (variant_id, scenario_id, location_id, variant_type_id).

## trees

Trees per forest state, stems, observations, SILVA output, tree structure, morphology lookups

[`axis_structures`](#treesaxis_structures) · [`bark_characteristics`](#treesbark_characteristics) · [`branch_elongation_habits`](#treesbranch_elongation_habits) · [`branching_patterns`](#treesbranching_patterns) · [`crown_architectures`](#treescrown_architectures) · [`crown_classes`](#treescrown_classes) · [`crown_foliage_profiles`](#treescrown_foliage_profiles) · [`crown_shapes`](#treescrown_shapes) · [`damage_agents`](#treesdamage_agents) · [`data_source_types`](#treesdata_source_types) · [`entity_matches`](#treesentity_matches) · [`geometric_crown_solids`](#treesgeometric_crown_solids) · [`growth_forms`](#treesgrowth_forms) · [`growth_orientations`](#treesgrowth_orientations) · [`growth_simulations`](#treesgrowth_simulations) · [`microhabitat_source_codes`](#treesmicrohabitat_source_codes) · [`microhabitat_types`](#treesmicrohabitat_types) · [`microhabitats`](#treesmicrohabitats) · [`observations`](#treesobservations) · [`phanerophyte_height_classes`](#treesphanerophyte_height_classes) · [`phenology_observations`](#treesphenology_observations) · [`qsm_cylinders`](#treesqsm_cylinders) · [`qsms`](#treesqsms) · [`root_system_types`](#treesroot_system_types) · [`roots`](#treesroots) · [`shoot_elongation_types`](#treesshoot_elongation_types) · [`simulation_runs`](#treessimulation_runs) · [`stems`](#treesstems) · [`straightness_types`](#treesstraightness_types) · [`taper_types`](#treestaper_types) · [`tree_changes`](#treestree_changes) · [`tree_graph_edges`](#treestree_graph_edges) · [`tree_part_types`](#treestree_part_types) · [`tree_status`](#treestree_status) · [`trees`](#treestrees)

### trees.axis_structures

Main axis configuration (single leader vs polycormic)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `axis_structure_id` | integer |  | serial |  |  |
| `axis_structure_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: primary key (axis_structure_id); unique (axis_structure_name).

### trees.bark_characteristics

Bark texture and appearance classifications

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `bark_characteristic_id` | integer |  | serial |  |  |
| `bark_characteristic_name` | character varying(100) |  |  |  |  |
| `description` | text | yes |  |  |  |
| `typical_species` | text | yes |  |  |  |

Constraints: primary key (bark_characteristic_id); unique (bark_characteristic_name).

### trees.branch_elongation_habits

Branch elongation patterns determining crown shape (acrotony, mesotony, basitony)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `elongation_habit_id` | integer |  | serial |  |  |
| `elongation_habit_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: primary key (elongation_habit_id); unique (elongation_habit_name).

### trees.branching_patterns

Branch arrangement patterns on stems

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `branching_pattern_id` | integer |  | serial |  |  |
| `branching_pattern_name` | character varying(100) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: primary key (branching_pattern_id); unique (branching_pattern_name).

### trees.crown_architectures

Crown architecture classification (excurrent, decurrent, etc.)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `crown_architecture_id` | integer |  | serial |  |  |
| `crown_architecture_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |
| `typical_examples` | text | yes |  |  | Example tree types with this architecture |

Constraints: primary key (crown_architecture_id); unique (crown_architecture_name).

### trees.crown_classes

Crown social/competitive position classification (FIA CCLCD / NEON canopyPosition analog)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `crown_class_id` | integer |  | serial |  |  |
| `crown_class_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: `CHECK (((crown_class_name)::text = ANY (ARRAY[('dominant'::character varying)::text, ('co_dominant'::character varying)::text, ('intermediate'::character varying)::text, ('overtopped'::character varying)::text, ('open_grown'::character varying)::text])))`; primary key (crown_class_id); unique (crown_class_name).

### trees.crown_foliage_profiles

Crown leaf area density/distribution (not per-leaf geometry -- QSM is wood-only) for growpy/PVE procedural leaf instancing

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `crown_foliage_profile_id` | bigint |  | serial |  |  |
| `tree_id` | integer |  |  | `trees.trees.tree_id` (cascade) |  |
| `process_id` | integer | yes |  | `shared.processes.process_id` (set null) |  |
| `distribution_type` | text |  |  |  | beta (Le Port et al. 2000) \| johnson_sb (Jerez et al. 2005) \| uniform (no species-specific shape known yet -- not a placeholder pretending to be fitted data) |
| `vertical_params` | numeric[] | yes |  |  | Distribution shape parameters (e.g. Beta's two shape params); NULL when distribution_type = uniform |
| `horizontal_params` | numeric[] | yes |  |  |  |
| `total_leaf_area_m2` | numeric(10,2) | yes |  |  |  |
| `source` | text |  |  |  | species_literature_default = literature parameters for this species; fitted = fit to our own data; measured = destructive/allometric measurement |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK ((distribution_type = ANY (ARRAY['beta'::text, 'johnson_sb'::text, 'uniform'::text])))`; `CHECK ((source = ANY (ARRAY['species_literature_default'::text, 'fitted'::text, 'measured'::text])))`; `CHECK ((total_leaf_area_m2 >= (0)::numeric))`; primary key (crown_foliage_profile_id).

### trees.crown_shapes

Common crown shape descriptions (pyramidal, conical, globose, etc.)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `crown_shape_id` | integer |  | serial |  |  |
| `crown_shape_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: primary key (crown_shape_id); unique (crown_shape_name).

### trees.damage_agents

Cause of tree damage, decline, or mortality (FIA AGENTCD analog)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `damage_agent_id` | integer |  | serial |  |  |
| `damage_agent_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: `CHECK (((damage_agent_name)::text = ANY (ARRAY[('none'::character varying)::text, ('insect'::character varying)::text, ('disease'::character varying)::text, ('fire'::character varying)::text, ('wind'::character varying)::text, ('snow_ice'::character varying)::text, ('drought'::character varying)::text, ('mechanical'::character varying)::text, ('animal'::character varying)::text, ('human_activity'::character varying)::text, ('competition'::character varying)::text, ('unknown'::character varying)::text])))`; primary key (damage_agent_id); unique (damage_agent_name).

### trees.data_source_types

How tree measurement data was collected or generated

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `data_source_type_id` | integer |  | serial |  |  |
| `data_source_type_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: primary key (data_source_type_id); unique (data_source_type_name).

### trees.entity_matches

Re-identification decisions: which physical tree (tree_entity_id) an observation belongs to, how that was decided and by whom. Revisable: a new decision supersedes the previous one, which is kept. Per observation the decisions form one chain, so exactly one is current (public.current_entity_matches).

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `entity_match_id` | bigint |  | serial |  |  |
| `observation_id` | bigint |  |  | `trees.observations.observation_id` (cascade) |  |
| `tree_entity_id` | uuid | yes |  |  | The physical tree the observation is assigned to: an existing entity for matched, a new UUID for new. NULL only for ambiguous. No foreign key: an entity is a UUID shared by tree rows, not a row of its own. |
| `decision` | character varying(20) |  |  |  | matched (an existing tree) \| new (no counterpart; a new entity) \| ambiguous (no safe decision; held for review). |
| `method` | character varying(100) |  |  |  | How the decision was reached. Deliberately unconstrained so a new method needs no migration; values in use: first_campaign (the first campaign at its site: every observation it makes is new), single_campaign (the only campaign at its site), tag_number (field tag or tree number), spatial (position gate plus attribute check, e.g. mutual nearest partner within 1 m and a compatible DBH), manual (a person's review). |
| `score` | numeric(4,3) | yes |  |  | Match confidence from 0 to 1, when the method gives one. |
| `reference_campaign_id` | integer | yes |  | `shared.campaigns.campaign_id` (set null) | The campaign matched against (the other half of the campaign pair). NULL when there was none, e.g. a single-campaign site. |
| `process_id` | integer | yes |  | `shared.processes.process_id` (set null) | The matching process and version, when a process decided. |
| `decided_by` | character varying(200) |  |  |  | Who decided: a person's e-mail or a process name. |
| `decided_at` | timestamp with time zone |  | `now()` |  |  |
| `supersedes_entity_match_id` | bigint | yes |  |  | The earlier decision on the same observation that this one replaces. Superseded decisions are kept, never deleted. |
| `notes` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK ((((decision)::text = 'ambiguous'::text) OR (tree_entity_id IS NOT NULL)))`; `CHECK (((decision)::text = ANY ((ARRAY['matched'::character varying, 'new'::character varying, 'ambiguous'::character varying])::text[])))`; `CHECK (((score >= (0)::numeric) AND (score <= (1)::numeric)))`; `CHECK ((supersedes_entity_match_id <> entity_match_id))`; primary key (entity_match_id); unique (entity_match_id, observation_id).

### trees.geometric_crown_solids

Geometric crown shape models for simulation (area, volume, drag calculations)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `geometric_crown_solid_id` | integer |  | serial |  |  |
| `geometric_crown_solid_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |
| `relative_lateral_area` | numeric(4,2) | yes |  |  | Relative frontal/lateral area (1.0 = cylinder baseline) |
| `relative_volume` | numeric(4,2) | yes |  |  | Relative crown volume (1.0 = cylinder baseline) |
| `relative_drag` | numeric(4,2) | yes |  |  | Relative wind drag coefficient (1.0 = cylinder baseline) |

Constraints: `CHECK (((relative_drag >= (0)::numeric) AND (relative_drag <= (1)::numeric)))`; `CHECK (((relative_lateral_area >= (0)::numeric) AND (relative_lateral_area <= (1)::numeric)))`; `CHECK (((relative_volume >= (0)::numeric) AND (relative_volume <= (1)::numeric)))`; primary key (geometric_crown_solid_id); unique (geometric_crown_solid_name).

### trees.growth_forms

General growth form classification (dendroid, arborescent, etc.)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `growth_form_id` | integer |  | serial |  |  |
| `growth_form_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: primary key (growth_form_id); unique (growth_form_name).

### trees.growth_orientations

Shoot growth orientation (orthotropic=vertical, plagiotrophic=horizontal)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `growth_orientation_id` | integer |  | serial |  |  |
| `growth_orientation_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: primary key (growth_orientation_id); unique (growth_orientation_name).

### trees.growth_simulations

Per-tree forest growth projections from SILVA, FVS, iLand, or manual estimation. One row per (run_id, tree_entity_id, projection_year). run_id groups all rows produced by a single simulation run.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `growth_simulation_id` | bigint |  | serial |  |  |
| `simulation_run_id` | uuid |  |  | `trees.simulation_runs.simulation_run_id` (cascade) | UUID identifying a single simulation run. All rows with the same run_id belong to one simulator execution and can be compared as a complete forest state. |
| `tree_entity_id` | uuid |  |  |  | Stable UUID of the physical tree (cross-variant identity from trees.trees.tree_entity_id). |
| `base_tree_id` | integer | yes |  | `trees.trees.tree_id` (set null) | trees.trees row (tree_id) used as the simulation input (baseline measurement). |
| `location_id` | integer | yes |  | `shared.locations.location_id` (cascade) |  |
| `plot_id` | integer | yes |  | `shared.plots.plot_id` (set null) |  |
| `scenario_id` | integer | yes |  | `shared.scenarios.scenario_id` (set null) |  |
| `taxon_id` | integer | yes |  | `shared.taxa.taxon_id` (set null) |  |
| `simulator_name` | character varying(100) |  |  |  |  |
| `simulator_version` | character varying(50) | yes |  |  |  |
| `projection_year` | integer |  |  |  | Calendar year this projection describes. |
| `time_delta_yrs` | numeric(8,2) | yes |  |  |  |
| `height_m` | numeric(6,2) | yes |  |  |  |
| `dbh_cm` | numeric(6,2) | yes |  |  |  |
| `basal_area_m2` | numeric(8,4) | yes |  |  |  |
| `crown_width_m` | numeric(6,2) | yes |  |  |  |
| `crown_base_height_m` | numeric(6,2) | yes |  |  |  |
| `volume_m3` | numeric(10,3) | yes |  |  |  |
| `biomass_kg` | numeric(12,2) | yes |  |  |  |
| `carbon_content_kg` | numeric(12,2) | yes |  |  |  |
| `health_score` | numeric(3,2) | yes |  |  |  |
| `is_mortality` | boolean |  | `false` |  | True if this tree dies in this projection time step. |
| `stand_basal_area_m2ha` | numeric(8,4) | yes |  |  | Stand-level basal area (m²/ha) — same value repeated for all trees in this run_id+Year. |
| `stand_volume_m3ha` | numeric(10,3) | yes |  |  |  |
| `stand_biomass_tha` | numeric(10,3) | yes |  |  |  |
| `stand_stem_count_ha` | integer | yes |  |  |  |
| `created_at` | timestamp with time zone |  | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK (((basal_area_m2 IS NULL) OR (basal_area_m2 >= (0)::numeric)))`; `CHECK (((biomass_kg IS NULL) OR (biomass_kg >= (0)::numeric)))`; `CHECK (((carbon_content_kg IS NULL) OR (carbon_content_kg >= (0)::numeric)))`; `CHECK (((crown_base_height_m IS NULL) OR (crown_base_height_m >= (0)::numeric)))`; `CHECK (((crown_base_height_m IS NULL) OR (height_m IS NULL) OR (crown_base_height_m <= height_m)))`; `CHECK (((crown_width_m IS NULL) OR (crown_width_m >= (0)::numeric)))`; `CHECK (((dbh_cm IS NULL) OR (dbh_cm > (0)::numeric)))`; `CHECK (((health_score IS NULL) OR ((health_score >= (0)::numeric) AND (health_score <= (1)::numeric))))`; `CHECK (((height_m IS NULL) OR (height_m > (0)::numeric)))`; `CHECK (((projection_year >= 1900) AND (projection_year <= 2300)))`; `CHECK (((simulator_name)::text = ANY (ARRAY[('SILVA'::character varying)::text, ('FVS'::character varying)::text, ('iLand'::character varying)::text, ('manual'::character varying)::text, ('other'::character varying)::text])))`; `CHECK (((stand_basal_area_m2ha IS NULL) OR (stand_basal_area_m2ha >= (0)::numeric)))`; `CHECK (((stand_biomass_tha IS NULL) OR (stand_biomass_tha >= (0)::numeric)))`; `CHECK (((stand_stem_count_ha IS NULL) OR (stand_stem_count_ha >= 0)))`; `CHECK (((stand_volume_m3ha IS NULL) OR (stand_volume_m3ha >= (0)::numeric)))`; `CHECK (((volume_m3 IS NULL) OR (volume_m3 >= (0)::numeric)))`; primary key (growth_simulation_id).

### trees.microhabitat_source_codes

Microhabitat codes of other recording schemes and the field-guide type each maps to. scheme integrateplus_2016: Kraus et al. (2016), Catalogue of tree microhabitats - Reference field list, Integrate+ Technical Paper, EFI; the codes of the Integrate+ marteloscopes and of GBIF dataset 10.15468/ocof3v. Loaded from data/lookups/microhabitat_source_codes.csv.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `source_code_id` | integer |  | serial |  |  |
| `code` | character varying(10) |  |  |  | Code as recorded in the source (e.g. CV14). Natural key of the lookup. |
| `scheme` | character varying(40) |  |  |  |  |
| `category` | character varying(60) | yes |  |  | Top level of the source scheme (Integrate+ 2016: Cavities, Injuries and wounds, Bark, Deadwood, Deformation / growth form, Epiphytes, Nests, Other). |
| `code_group` | character varying(80) | yes |  |  |  |
| `label` | text |  |  |  |  |
| `type_number` | smallint | yes |  | `trees.microhabitat_types.type_number` | Field-guide type the code maps to; NULL when match = none. |
| `match` | character varying(12) |  |  |  | same: same concept, the code's threshold at or above the guide's; approximate: same concept with a lower threshold or a broader or narrower definition (see match_note); none: no type in the guide. |
| `match_note` | text | yes |  |  |  |

Constraints: `CHECK (((match)::text = ANY ((ARRAY['same'::character varying, 'approximate'::character varying, 'none'::character varying])::text[])))`; `CHECK ((((match)::text = 'none'::text) = (type_number IS NULL)))`; primary key (source_code_id); unique (code).

### trees.microhabitat_types

Tree-related microhabitat types after Bütler, Lachat, Krumm, Kraus & Larrieu (2024), Field Guide to Tree-related Microhabitats, 2nd ed., WSL Birmensdorf, which extends the typology of Larrieu et al. 2018 (Ecol. Indic. 84:194-207) to 52 types in 17 groups and 7 forms. Loaded from data/lookups/microhabitat_types.csv.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `microhabitat_type_id` | integer |  | serial |  |  |
| `type_number` | smallint |  |  |  | Type number in the field guide (1-52). Natural key of the lookup. |
| `type_name` | character varying(100) |  |  |  |  |
| `form` | character varying(60) |  |  |  | One of the 7 forms: Cavities; Tree injuries and exposed wood; Crown deadwood; Excrescences; Fungal fruiting bodies and slime moulds; Epiphytic and epixylic structures; Exudates. |
| `type_group` | character varying(80) |  |  |  | One of the 17 groups within the form (e.g. Rot-holes, Concavities, Exposed sapwood). |
| `minimum_size` | text | yes |  |  | Minimum size for the microhabitat to be recorded, as stated in the field guide; "experts' threshold" where the guide marks it so. |
| `frequency_natural` | character varying(40) | yes |  |  | Frequency in natural forest as given in the guide (rare, relatively rare, relatively common, common, or a range), from a European database. |
| `frequency_managed` | character varying(40) | yes |  |  | Frequency in managed forest, same scale as frequency_natural. |
| `replacement_rate` | character varying(40) | yes |  |  | How fast the microhabitat forms again in a stand (very slow to rapid), as given in the guide. |
| `is_difficult_to_monitor` | boolean |  | `false` |  | True where the guide marks the type DM: hard to monitor routinely because of size, location or sporadic occurrence. |
| `description` | text | yes |  |  |  |

Constraints: `CHECK (((type_number >= 1) AND (type_number <= 99)))`; primary key (microhabitat_type_id); unique (type_name); unique (type_number).

### trees.microhabitats

Tree-related microhabitats, one row per tree x microhabitat. Measured and reference rows carry a campaign; predicted rows carry the process (model) and a probability and are never observations.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `microhabitat_id` | integer |  | serial |  |  |
| `tree_id` | integer |  |  | `trees.trees.tree_id` (cascade) | The tree record (one tree in one variant) the microhabitat was found on. |
| `microhabitat_type_id` | integer | yes |  | `trees.microhabitat_types.microhabitat_type_id` | Field-guide type; for rows imported with a source code, the type the code maps to (NULL when the code has no type). |
| `source_code_id` | integer | yes |  | `trees.microhabitat_source_codes.source_code_id` | Code as recorded by the source scheme, kept so an import stays lossless; NULL for rows recorded directly against a type. |
| `count` | integer |  | `1` |  | Number of microhabitats of this kind on the tree, as recorded. |
| `height_m` | numeric(5,2) | yes |  |  | Height on the stem in metres, where recorded. |
| `provenance` | character varying(12) |  |  |  | measured: own survey; reference: imported from a published dataset (see the campaign's citation and licence); predicted: generated by a model (process_id, probability). Views that count biodiversity filter predicted rows out. |
| `probability` | numeric(5,4) | yes |  |  | Model probability of the microhabitat, for predicted rows. |
| `campaign_id` | integer | yes |  | `shared.campaigns.campaign_id` (set null) |  |
| `process_id` | integer | yes |  | `shared.processes.process_id` (set null) |  |
| `observation_date` | date | yes |  |  |  |
| `source_attributes` | jsonb | yes |  |  | Source fields kept as delivered (e.g. GBIF occurrence key, raw code and value). |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK ((count >= 1))`; `CHECK ((height_m >= (0)::numeric))`; `CHECK (((microhabitat_type_id IS NOT NULL) OR (source_code_id IS NOT NULL)))`; `CHECK (((probability >= (0)::numeric) AND (probability <= (1)::numeric)))`; `CHECK (((provenance)::text = ANY ((ARRAY['measured'::character varying, 'reference'::character varying, 'predicted'::character varying])::text[])))`; `CHECK ((((provenance)::text <> 'predicted'::text) OR ((process_id IS NOT NULL) AND (probability IS NOT NULL))))`; primary key (microhabitat_id); unique (tree_id, provenance, source_code_id).

### trees.observations

One tree as detected or measured by one campaign: the input of re-identification. A field-inventory tree points at its tree row (tree_id) and needs no copied attributes; a detection from a point cloud carries its own position and attributes plus point_cloud_id and instance_id. The link to a physical tree is decided in trees.entity_matches, never here.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `observation_id` | bigint |  | serial |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `campaign_id` | integer |  |  | `shared.campaigns.campaign_id` | The campaign (dataset) that made the observation; decides who may read it (access levels). |
| `process_id` | integer | yes |  | `shared.processes.process_id` (set null) | The detection or measurement process (e.g. a segmentation pipeline and version). |
| `tree_id` | integer | yes |  | `trees.trees.tree_id` (set null) | The tree row that carries this observation in its campaign's variant, when there is one: the field tree itself, or the tree created for a detection decided as new. At most one observation per tree row. |
| `point_cloud_id` | integer | yes |  | `point_clouds.point_clouds.point_cloud_id` (set null) | The point cloud the tree was detected in. |
| `instance_id` | text | yes |  |  | The tree's label within that point cloud (e.g. TreeID). Unique per point cloud; requires point_cloud_id. |
| `observed_on` | date | yes |  |  |  |
| `position` | geometry(Point,4326) | yes |  |  | Stem position as observed, WGS84. NULL when the observation is a tree row, which holds the position. |
| `position_uncertainty_m` | numeric(6,3) | yes |  |  | Planimetric position uncertainty in metres, as the source states it. |
| `taxon_id` | integer | yes |  | `shared.taxa.taxon_id` (set null) |  |
| `dbh_cm` | numeric(6,2) | yes |  |  | DBH as observed, centimetres. NULL when the observation is a tree row. |
| `height_m` | numeric(6,2) | yes |  |  | Height as observed, metres. NULL when the observation is a tree row. |
| `source_attributes` | jsonb | yes |  |  | Source fields without a column of their own, as a JSON object keyed by the source's names. |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK ((dbh_cm > (0)::numeric))`; `CHECK (((height_m > (0)::numeric) AND (height_m <= (200)::numeric)))`; `CHECK (((instance_id IS NULL) OR (point_cloud_id IS NOT NULL)))`; `CHECK ((position_uncertainty_m >= (0)::numeric))`; `CHECK (((source_attributes IS NULL) OR (jsonb_typeof(source_attributes) = 'object'::text)))`; `CHECK (((tree_id IS NOT NULL) OR ("position" IS NOT NULL)))`; primary key (observation_id).

### trees.phanerophyte_height_classes

Tree height classification (mega/meso/micro-phanerophyte)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `height_class_id` | integer |  | serial |  |  |
| `height_class_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |
| `min_height_m` | numeric(6,2) | yes |  |  | Minimum height for this class (NULL = no lower bound) |
| `max_height_m` | numeric(6,2) | yes |  |  | Maximum height for this class (NULL = no upper bound) |

Constraints: `CHECK ((max_height_m > (0)::numeric))`; `CHECK ((min_height_m >= (0)::numeric))`; `CHECK (((min_height_m IS NULL) OR (max_height_m IS NULL) OR (min_height_m < max_height_m)))`; primary key (height_class_id); unique (height_class_name).

### trees.phenology_observations

Tree phenology observations tracking seasonal development phases

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `phenology_observation_id` | integer |  | serial |  |  |
| `tree_id` | integer |  |  | `trees.trees.tree_id` (cascade) |  |
| `observation_date` | date |  |  |  |  |
| `phenophase_type` | character varying(50) |  |  |  | Type of phenological phase being observed |
| `phenophase_status` | character varying(50) | yes |  |  | Current status of the phenophase |
| `intensity_percent` | numeric(5,2) | yes |  |  | Intensity of the phenophase (0-100%) |
| `observer` | character varying(200) | yes |  |  |  |
| `notes` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK (((intensity_percent >= (0)::numeric) AND (intensity_percent <= (100)::numeric)))`; `CHECK (((phenophase_status)::text = ANY (ARRAY[('not_started'::character varying)::text, ('beginning'::character varying)::text, ('intermediate'::character varying)::text, ('peak'::character varying)::text, ('ending'::character varying)::text, ('completed'::character varying)::text])))`; `CHECK (((phenophase_type)::text = ANY (ARRAY[('bud_break'::character varying)::text, ('leaf_out'::character varying)::text, ('flowering'::character varying)::text, ('fruit_set'::character varying)::text, ('leaf_color'::character varying)::text, ('leaf_fall'::character varying)::text, ('dormancy'::character varying)::text])))`; primary key (phenology_observation_id).

### trees.qsm_cylinders

QSM cylinder geometry, Real Twig / rTwig standardised column set -- ~10^3-10^4 rows per tree

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `qsm_cylinder_id` | bigint |  | serial |  |  |
| `qsm_id` | bigint |  |  | `trees.qsms.qsm_id` (cascade) |  |
| `cylinder_index` | integer |  |  |  | Cylinder id within the QSM, as published (rTwig 'id') |
| `parent_cylinder_index` | integer | yes |  |  | Parent cylinder_index, self-referenced by index (not FK) to match the source files -- 0 for the base cylinder, per rTwig convention |
| `start_point` | geometry(PointZ) | yes |  |  | Cylinder base coordinate in the QSM's local frame (trees.qsms.local_crs / origin_position) |
| `axis` | double precision[] | yes |  |  | Unit vector [x,y,z] from cylinder base to top |
| `length_m` | numeric(8,4) |  |  |  | Cylinder length; 0 is allowed because TreeQSM output contains zero-length cylinders that other cylinders hang off |
| `radius_m` | numeric(8,5) |  |  |  | Radius as the source delivered it: radius-corrected where the source corrects (see trees.qsms.is_corrected), raw otherwise |
| `branch_index` | integer | yes |  |  | Axis (branch) id from 1, by the lab's single axis rule (the child with the longer supported subtree continues the axis), not the producing tool's own id |
| `branch_order` | integer | yes |  |  | Axis order, 0 = trunk, by the same single axis rule |
| `branch_position` | integer | yes |  |  | Position along the axis, from 1 at its base |
| `part_type_id` | smallint | yes |  | `trees.tree_part_types.part_type_id` | CityGML part semantic (trunk/branch/twig) -- see trees.tree_part_types; assignment rule documented in this migration's header |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `raw_radius_m` | numeric(8,5) | yes |  |  | Radius of the fitted cylinder before any correction (rTwig raw_radius, TreeQSM UnmodRadius); NULL when the source does not keep it |
| `is_virtual` | boolean |  | `false` |  | Cylinder added to bridge a gap in the point cloud (TreeQSM added, TreeML addedVirtual), not fitted to points |

Constraints: `CHECK (((axis IS NULL) OR (array_length(axis, 1) = 3)))`; `CHECK ((branch_order >= 0))`; `CHECK ((length_m >= (0)::numeric))`; `CHECK ((radius_m >= (0)::numeric))`; `CHECK (((raw_radius_m IS NULL) OR (raw_radius_m >= (0)::numeric)))`; primary key (qsm_cylinder_id); unique (qsm_id, cylinder_index).

### trees.qsms

QSM (Quantitative Structure Model) reconstructions -- one row per reconstruction, several per physical tree possible

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `qsm_id` | bigint |  | serial |  |  |
| `tree_entity_id` | uuid |  |  |  | Stable physical-tree identity (trees.trees.tree_entity_id) -- groups QSMs of the same tree across scans/tools/parameter sets |
| `tree_id` | integer |  |  | `trees.trees.tree_id` (cascade) |  |
| `point_cloud_id` | integer | yes |  | `point_clouds.point_clouds.point_cloud_id` (set null) |  |
| `process_id` | integer | yes |  | `shared.processes.process_id` (set null) |  |
| `lod` | smallint | yes |  |  | CityGML representation level of detail, 0-4: 0 = 2D footprint, 1 = 2.5D height/root depth, 2 = crown + trunk as separable volumes, 3 = 3D morphological structure, 4 = internal detail plus structured semantics. This is the ONLY meaning of "LoD" in this database. It is not a rendering resolution and not a count of which parts exist -- for those see the render-resolution and structural-detail axes in docs/level-of-detail-vocabulary.md (XRFF-404). |
| `local_crs` | text | yes |  |  | CRS of the cylinder coordinates in trees.qsmcylinders, or the literal value 'local' if none |
| `origin_position` | geometry(PointZ,4326) | yes |  |  | Georeferences the local cylinder coordinate frame |
| `cylinder_count` | integer | yes |  |  |  |
| `total_volume_m3` | numeric(10,3) | yes |  |  | QSM-derived total volume -- kept separate from the allometric trees.trees.volume_m3 |
| `trunk_volume_m3` | numeric(10,3) | yes |  |  |  |
| `branch_volume_m3` | numeric(10,3) | yes |  |  |  |
| `dbh_qsm_cm` | numeric(6,2) | yes |  |  | DBH as derived from the QSM -- kept separate from trees.stems.dbh_cm to allow validating one against the other |
| `height_qsm_m` | numeric(6,2) | yes |  |  |  |
| `crown_area_qsm_m2` | numeric(10,2) | yes |  |  |  |
| `is_corrected` | boolean |  | `false` |  | Raw TreeQSM (false) vs Real Twig radius-corrected (true) |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK ((branch_volume_m3 >= (0)::numeric))`; `CHECK ((crown_area_qsm_m2 >= (0)::numeric))`; `CHECK ((cylinder_count >= 0))`; `CHECK (((dbh_qsm_cm > (0)::numeric) AND (dbh_qsm_cm <= (1000)::numeric)))`; `CHECK (((height_qsm_m > (0)::numeric) AND (height_qsm_m <= (200)::numeric)))`; `CHECK (((lod >= 0) AND (lod <= 4)))`; `CHECK ((total_volume_m3 >= (0)::numeric))`; `CHECK ((trunk_volume_m3 >= (0)::numeric))`; primary key (qsm_id).

### trees.root_system_types

Root system morphology lookup (Koestler et al. 1968 classification; Guerrero Inigez 2017 LoD-matched geometric models)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `root_system_type_id` | smallint |  | serial |  |  |
| `root_system_type_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: `CHECK (((root_system_type_name)::text = ANY (ARRAY[('tap_root'::character varying)::text, ('heart_root'::character varying)::text, ('lateral_root'::character varying)::text])))`; primary key (root_system_type_id); unique (root_system_type_name).

### trees.roots

Root system classification/geometry (Guerrero Inigez 2017 LoD-matched models) -- classifiable from species now, geometrized later

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `root_id` | bigint |  | serial |  |  |
| `tree_entity_id` | uuid |  |  |  | Stable physical-tree identity (trees.trees.tree_entity_id) |
| `tree_id` | integer |  |  | `trees.trees.tree_id` (cascade) |  |
| `root_system_type_id` | smallint |  |  | `trees.root_system_types.root_system_type_id` |  |
| `lod` | smallint | yes |  |  | CityGML representation level of detail, 0-4; same ladder as trees.qsms.lod. Read together with geometry_class: implicit = a prototype instanced with a transform (a generic asset placed on this tree), explicit = this tree's own geometry. The number alone cannot tell those apart. See docs/level-of-detail-vocabulary.md (XRFF-404). |
| `geometry_class` | text | yes |  |  | implicit = prototype instanced with a transform, so LoD2-LoD3 at best; explicit = this tree's own measured geometry, which is what qualifies a row as LoD4. Always interpreted alongside lod, never on its own. See docs/citygml-qsm-mapping.md §5. |
| `root_depth_m` | numeric(6,2) | yes |  |  |  |
| `root_spread_radius_m` | numeric(6,2) | yes |  |  |  |
| `process_id` | integer | yes |  | `shared.processes.process_id` (set null) |  |
| `source` | text |  |  |  | species_default = classified from silvics literature, no measurement; field_observed = seen but not measured; measured = geometry actually captured |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK (((geometry_class IS NULL) OR (geometry_class = ANY (ARRAY['implicit'::text, 'explicit'::text]))))`; `CHECK (((lod >= 0) AND (lod <= 4)))`; `CHECK ((root_depth_m >= (0)::numeric))`; `CHECK ((root_spread_radius_m >= (0)::numeric))`; `CHECK ((source = ANY (ARRAY['species_default'::text, 'field_observed'::text, 'measured'::text])))`; primary key (root_id).

### trees.shoot_elongation_types

Shoot elongation classification (long, short, spur shoots)

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `shoot_elongation_type_id` | integer |  | serial |  |  |
| `shoot_elongation_type_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: primary key (shoot_elongation_type_id); unique (shoot_elongation_type_name).

### trees.simulation_runs

One row per forest growth simulation run: what was simulated, by which simulator, and with which parameters. trees.growth_simulations holds the per-tree result rows of a run and references this table by run_id.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `simulation_run_id` | uuid |  |  |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `scenario_id` | integer | yes |  | `shared.scenarios.scenario_id` (set null) |  |
| `base_variant_id` | integer | yes |  | `shared.variants.variant_id` (set null) | shared.variants row the run was projected forward from. The reproducibility anchor: variant names are reused and deleted by --replace, so the reference is stored, not the name. |
| `base_year` | integer | yes |  |  | Calendar year of the base variant (year zero). First projected year = base_year + one simulator period. |
| `simulator_name` | character varying(100) |  |  |  |  |
| `simulator_version` | character varying(50) | yes |  |  |  |
| `process_id` | integer | yes |  | `shared.processes.process_id` (set null) | shared.processes row the run registered itself under (algorithm, version, citation). |
| `horizon_years` | integer | yes |  |  | Projection horizon in years, as requested (silva-connector: --years, a multiple of 5). |
| `seed` | integer | yes |  |  | Random seed. The one parameter that makes two otherwise identical runs differ, and the reason this table exists. |
| `is_mortality_enabled` | boolean | yes |  |  | True if the simulator was allowed to kill trees during the run. |
| `is_promoted` | boolean | yes |  |  | True if the run wrote the shared.variants chain UE reads when it ran. Never cleared: a later promoted run of the same location and scenario (--replace) takes the chain over, and public.simulation_runs.holds_variant_chain marks the one that holds it now. False for a comparison-only run (silva-connector --no-promote). |
| `run_params` | jsonb |  | `'{}'::jsonb` |  | Simulator-specific parameters as named keys, e.g. {"competition": "sf_polygon", "variant_prefix": "silva", "replace": true}. Named parameters only -- never a command line. An absent key on a run predating 2026-09-02 means the value was not recorded, not that it was unset. |
| `created_at` | timestamp with time zone |  | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK (((base_year IS NULL) OR ((base_year >= 1900) AND (base_year <= 2300))))`; `CHECK (((horizon_years IS NULL) OR (horizon_years >= 0)))`; `CHECK ((jsonb_typeof(run_params) = 'object'::text))`; `CHECK (((simulator_name)::text = ANY (ARRAY['SILVA'::text, 'FVS'::text, 'iLand'::text, 'manual'::text, 'other'::text])))`; primary key (simulation_run_id).

### trees.stems

Individual stem measurements for multi-stem trees

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `stem_id` | integer |  | serial |  |  |
| `tree_id` | integer |  |  | `trees.trees.tree_id` (cascade) |  |
| `stem_number` | integer |  |  |  | Stem number (1=main stem, 2+=secondary stems) |
| `taper_type_id` | integer | yes |  | `trees.taper_types.taper_type_id` |  |
| `straightness_type_id` | integer | yes |  | `trees.straightness_types.straightness_type_id` |  |
| `dbh_cm` | numeric(6,2) | yes |  |  | Stem diameter in centimetres at the measuring height: dbh_measuring_height_m, else the sampling design's, else 1.3 m. |
| `taper_ratio` | numeric(4,3) | yes |  |  | Ratio of top diameter to bottom diameter |
| `sweep_cm_per_m` | numeric(5,2) | yes |  |  | Maximum horizontal deviation per meter of height |
| `stem_height_m` | numeric(6,2) | yes |  |  |  |
| `stem_volume_m3` | numeric(10,3) | yes |  |  |  |
| `bark_thickness_mm` | numeric(5,2) | yes |  |  |  |
| `wood_density_kg_m3` | numeric(6,2) | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `dbh_measuring_height_m` | numeric(4,2) | yes |  |  | Height at which dbh_cm was measured, when it differs from the design's (e.g. raised above a buttress or a fork). NULL = the design's height, 1.3 m without a design. |

Constraints: `CHECK (((bark_thickness_mm >= (0)::numeric) AND (bark_thickness_mm <= (200)::numeric)))`; `CHECK (((dbh_cm > (0)::numeric) AND (dbh_cm <= (1000)::numeric)))`; `CHECK (((dbh_measuring_height_m IS NULL) OR (dbh_measuring_height_m > (0)::numeric)))`; `CHECK (((stem_height_m > (0)::numeric) AND (stem_height_m <= (200)::numeric)))`; `CHECK ((stem_number >= 1))`; `CHECK ((stem_volume_m3 >= (0)::numeric))`; `CHECK ((sweep_cm_per_m >= (0)::numeric))`; `CHECK (((taper_ratio >= (0)::numeric) AND (taper_ratio <= (1)::numeric)))`; `CHECK (((wood_density_kg_m3 >= (100)::numeric) AND (wood_density_kg_m3 <= (2000)::numeric)))`; primary key (stem_id); unique (tree_id, stem_number).

### trees.straightness_types

Stem straightness classifications

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `straightness_type_id` | integer |  | serial |  |  |
| `straightness_type_name` | character varying(100) |  |  |  |  |
| `description` | text | yes |  |  |  |
| `deviation_angle_min_deg` | numeric(5,2) | yes |  |  |  |
| `deviation_angle_max_deg` | numeric(5,2) | yes |  |  |  |

Constraints: `CHECK (((deviation_angle_max_deg >= (0)::numeric) AND (deviation_angle_max_deg <= (90)::numeric)))`; `CHECK (((deviation_angle_min_deg >= (0)::numeric) AND (deviation_angle_min_deg <= (90)::numeric)))`; `CHECK ((deviation_angle_min_deg <= deviation_angle_max_deg))`; primary key (straightness_type_id); unique (straightness_type_name).

### trees.taper_types

Stem taper form classifications

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `taper_type_id` | integer |  | serial |  |  |
| `taper_type_name` | character varying(100) |  |  |  |  |
| `description` | text | yes |  |  |  |
| `typical_taper_ratio_min` | numeric(4,3) | yes |  |  | Minimum typical taper ratio (diameter at top / diameter at bottom) |
| `typical_taper_ratio_max` | numeric(4,3) | yes |  |  |  |

Constraints: `CHECK (((typical_taper_ratio_max >= (0)::numeric) AND (typical_taper_ratio_max <= (1)::numeric)))`; `CHECK (((typical_taper_ratio_min >= (0)::numeric) AND (typical_taper_ratio_min <= (1)::numeric)))`; `CHECK ((typical_taper_ratio_min <= typical_taper_ratio_max))`; primary key (taper_type_id); unique (taper_type_name).

### trees.tree_changes

Changes to a tree between two inventories (harvest, corrections), one row per tree and attribute. Measured rows stay untouched; trees.v_trees_current lays the changes in force (active, conflict) over the newest measurement.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `change_id` | bigint |  | serial |  |  |
| `tree_entity_id` | uuid |  |  |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `base_tree_id` | integer | yes |  | `trees.trees.tree_id` (set null) |  |
| `attribute` | text |  |  |  |  |
| `old_value` | jsonb | yes |  |  | The value the author saw. Written only if the tree still showed it (optimistic check). |
| `new_value` | jsonb |  |  |  |  |
| `kind` | text |  |  |  |  |
| `source` | text |  | `'app'::text` |  |  |
| `event_date` | date |  |  |  |  |
| `plan_id` | integer | yes |  | `management.plans.plan_id` (set null) |  |
| `management_event_id` | integer | yes |  | `shared.management_events.management_event_id` (set null) |  |
| `state` | text |  | `'active'::text` |  |  |
| `state_note` | text | yes |  |  |  |
| `survey_uuid` | uuid | yes |  |  |  |
| `created_at` | timestamp with time zone |  | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `resolved_at` | timestamp with time zone | yes |  |  |  |
| `resolved_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK ((attribute = ANY (ARRAY['species_id'::text, 'dbh_cm'::text, 'height_m'::text, 'tree_status_id'::text, 'quality_rvr'::text, 'position'::text])))`; `CHECK ((kind = ANY (ARRAY['correction'::text, 'harvest'::text])))`; `CHECK (((kind <> 'harvest'::text) OR (attribute = 'tree_status_id'::text)))`; `CHECK ((new_value <> 'null'::jsonb))`; `CHECK ((source = ANY (ARRAY['app'::text, 'qfield'::text])))`; `CHECK ((state = ANY (ARRAY['active'::text, 'conflict'::text, 'confirmed'::text, 'superseded'::text, 'replaced'::text, 'rejected'::text])))`; primary key (change_id).

### trees.tree_graph_edges

QSM topology edges whose type deviates from the trees.qsmcylinders parent-chain default ('observed'); see this migration's header for the observed/synthetic/derived distinction

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `tree_graph_edge_id` | bigint |  | serial |  |  |
| `qsm_id` | bigint |  |  | `trees.qsms.qsm_id` (cascade) |  |
| `from_cylinder_index` | integer |  |  |  | Parent cylinder_index -- the CityGML Edge's first Node |
| `to_cylinder_index` | integer |  |  |  | Child cylinder_index -- the CityGML Edge's second Node |
| `edge_type` | text |  |  |  | observed = measured by the source; synthetic = the source itself flagged this as inferred; derived = we added/overrode it ourselves |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |

Constraints: `CHECK ((edge_type = ANY (ARRAY['observed'::text, 'synthetic'::text, 'derived'::text])))`; primary key (tree_graph_edge_id); unique (qsm_id, from_cylinder_index, to_cylinder_index).

### trees.tree_part_types

CityGML tree feature-class lookup (Ambarwari et al. 2024) -- join point for a future CityGML ADE

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `part_type_id` | smallint |  | serial |  |  |
| `part_type_name` | character varying(50) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: `CHECK (((part_type_name)::text = ANY (ARRAY[('root'::character varying)::text, ('trunk'::character varying)::text, ('branch'::character varying)::text, ('twig'::character varying)::text, ('leaf'::character varying)::text, ('crown'::character varying)::text])))`; primary key (part_type_id); unique (part_type_name).

### trees.tree_status

Tree health and status classification

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `tree_status_id` | integer |  | serial |  |  |
| `tree_status_name` | character varying(100) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: `CHECK (((tree_status_name)::text = ANY (ARRAY[('healthy'::character varying)::text, ('stressed'::character varying)::text, ('declining'::character varying)::text, ('dead'::character varying)::text, ('harvested'::character varying)::text, ('missing'::character varying)::text, ('downed'::character varying)::text, ('broken'::character varying)::text])))`; primary key (tree_status_id); unique (tree_status_name).

### trees.trees

Tree measurement and simulation records with spatial positions

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `tree_id` | integer |  | serial |  | Unique row identifier for this tree record |
| `tree_entity_id` | uuid | yes | `gen_random_uuid()` |  | Persistent UUID identifying the physical tree across all variants. Unique within a variant (trees_variant_entity_key). How an entity was assigned across campaigns is recorded in trees.entity_matches. |
| `variant_id` | integer |  |  |  | Forest state group — all trees sharing this variant_id belong to the same time step within a scenario. Use for UE time-travel switching. |
| `parent_tree_id` | integer | yes |  | `trees.trees.tree_id` (set null) | Parent tree record for tracking growth or modifications |
| `point_cloud_id` | integer | yes |  | `point_clouds.point_clouds.point_cloud_id` (set null) | Source point cloud if tree was detected from LiDAR |
| `campaign_id` | integer | yes |  | `shared.campaigns.campaign_id` (set null) | Data collection campaign this measurement belongs to |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `plot_id` | integer | yes |  | `shared.plots.plot_id` (set null) | Sub-plot within the location where tree is located |
| `scenario_id` | integer |  |  |  |  |
| `variant_type_id` | integer |  |  | `shared.variant_types.variant_type_id` |  |
| `process_id` | integer | yes |  | `shared.processes.process_id` (set null) |  |
| `taxon_id` | integer | yes |  | `shared.taxa.taxon_id` (set null) |  |
| `tree_status_id` | integer | yes |  | `trees.tree_status.tree_status_id` |  |
| `branching_pattern_id` | integer | yes |  | `trees.branching_patterns.branching_pattern_id` |  |
| `bark_characteristic_id` | integer | yes |  | `trees.bark_characteristics.bark_characteristic_id` |  |
| `measurement_date` | date | yes |  |  | Actual date of field measurement (may differ from created_at) |
| `data_source_type_id` | integer | yes |  | `trees.data_source_types.data_source_type_id` (set null) | FK to trees.data_source_types — how the data was collected or generated |
| `height_m` | numeric(6,2) | yes |  |  |  |
| `height_source` | character varying(50) | yes |  |  | How height_m was arrived at. NULL means unrecorded -- it is not a claim that the height was measured. Values in use: 'measured' (field instrument), 'measured_tls' (terrestrial laser scan, scripts/import/import_tls_heights.py), 'allometric_fitted_species' / 'allometric_fitted_leaf_type' (Naslund H-D curve fitted to this database's measured trees, per species or pooled per leaf type, see scripts/import/fill_missing_heights.py), 'allometric_yield_table' (yield-table height, scripts/seed/ecosense_canopy_height_fix.sql), 'allometric_fitted_site_scan' (curve fitted to the scanned trees of the same site and species, for thin trees that carried the canopy height: an estimate, right on average only, typical error of a single tree 3.3 m, scripts/import/replace_canopy_heights.py), 'simulated_silva' (SILVA projection, see silva-connector). Pair with data_source_type_id, which records how the tree record as a whole was produced, and process_id, which identifies the run. |
| `crown_width_m` | numeric(6,2) | yes |  |  |  |
| `crown_base_height_m` | numeric(6,2) | yes |  |  |  |
| `crown_boundary` | geometry(Polygon,4326) | yes |  |  | PostGIS polygon defining crown extent |
| `crown_offset_x_m` | numeric(5,2) | yes |  |  | Crown center offset from trunk position (X/East-West in meters) |
| `crown_offset_y_m` | numeric(5,2) | yes |  |  | Crown center offset from trunk position (Y/North-South in meters) |
| `volume_m3` | numeric(10,3) | yes |  |  |  |
| `position` | geometry(Point,4326) |  |  |  | PostGIS point for tree location in WGS84 |
| `position_original` | geometry | yes |  |  | Original coordinates in source CRS before WGS84 transformation |
| `source_crs` | integer | yes |  |  | EPSG code of original coordinate reference system for position_original |
| `lean_angle_deg` | numeric(5,2) | yes |  |  |  |
| `lean_direction_azimuth` | integer | yes |  |  |  |
| `time_delta_yrs` | numeric(8,2) | yes |  |  | Time elapsed since parent variant (for growth simulations) |
| `age_years` | integer | yes |  |  |  |
| `health_score` | numeric(3,2) | yes |  |  | Tree health assessment score (0=dead, 1=optimal) |
| `biomass_kg` | numeric(12,2) | yes |  |  |  |
| `carbon_content_kg` | numeric(12,2) | yes |  |  |  |
| `species_confidence` | numeric(3,2) | yes |  |  | Confidence in species identification (0-1) |
| `position_confidence` | numeric(3,2) | yes |  |  | Confidence in position accuracy (0-1) |
| `height_confidence` | numeric(3,2) | yes |  |  | Confidence in height measurement (0-1) |
| `status_change_date` | date | yes |  |  | Date when tree status changed (e.g., mortality date) |
| `tree_number` | integer | yes |  |  | Local tree identifier within the location/plot (e.g., 62 in ecosense plot 4, or 367 in mathisle) |
| `field_notes` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |
| `height_class_id` | integer | yes |  | `trees.phanerophyte_height_classes.height_class_id` | Phanerophyte height classification |
| `crown_architecture_id` | integer | yes |  | `trees.crown_architectures.crown_architecture_id` | Crown architecture type (excurrent, decurrent, etc.) |
| `elongation_habit_id` | integer | yes |  | `trees.branch_elongation_habits.elongation_habit_id` | Branch elongation pattern (acrotony, mesotony, basitony) |
| `growth_orientation_id` | integer | yes |  | `trees.growth_orientations.growth_orientation_id` | Predominant growth orientation (orthotropic/plagiotrophic) |
| `shoot_elongation_type_id` | integer | yes |  | `trees.shoot_elongation_types.shoot_elongation_type_id` | Typical shoot elongation type |
| `crown_shape_id` | integer | yes |  | `trees.crown_shapes.crown_shape_id` | Observed crown shape |
| `geometric_crown_solid_id` | integer | yes |  | `trees.geometric_crown_solids.geometric_crown_solid_id` | Geometric model for crown volume/drag calculations |
| `axis_structure_id` | integer | yes |  | `trees.axis_structures.axis_structure_id` | Main axis structure (single leader/polycormic) |
| `growth_form_id` | integer | yes |  | `trees.growth_forms.growth_form_id` | General growth form classification |
| `live_crown_ratio` | numeric(4,3) | yes | generated: `CASE WHEN ((height_m IS NOT NULL) AND (height_m > (0)::numeric) AND (crown_base_height_m IS NOT NULL)) THEN ((height_m - crown_base_height_m) / height_m) ELSE NULL::numeric END` |  | Computed ratio of live crown height to total tree height |
| `crown_class_id` | integer | yes |  | `trees.crown_classes.crown_class_id` | Crown competitive/social position (dominant/co_dominant/intermediate/overtopped/open_grown) |
| `damage_agent_id` | integer | yes |  | `trees.damage_agents.damage_agent_id` | Primary agent responsible for observed damage or decline, if any |
| `defoliation_percent` | numeric(5,2) | yes |  |  | ICP Forests-style defoliation assessment (0-100%, in 5% steps by convention) |
| `discolouration_percent` | numeric(5,2) | yes |  |  | ICP Forests-style foliage discolouration assessment (0-100%) |
| `crown_transparency_percent` | numeric(5,2) | yes |  |  | ICP Forests-style crown transparency assessment (0-100%) |
| `sensor_ref` | character varying(100) | yes |  |  | Source-agnostic reference identifying the sensor cluster installed on this tree. Matches the prefix of sensor.sensors.serial_number, so all of a tree's sensors resolve from it. For the current Ecosense data this value is the external provider's name prefix (e.g. Beech_Mixed_8), but the column carries no provider semantics. NULL for non-instrumented trees. |
| `source_tree_id` | text | yes |  |  | The producer's own identifier of this tree (e.g. Pathfinder tree_id, a 3Dtrees.earth instance id). Unique per campaign and variant, so re-importing or re-pushing the same inventory is idempotent. Requires campaign_id. |
| `source_attributes` | jsonb | yes |  |  | Protocol-specific codes without a column of their own, as a JSON object keyed by the source's column names (e.g. {"canopy_layer": "1", "rs_visibility": "2", "species_raw": "Larix_europaea"}). The protocol is the plot's sampling design. A code becomes a column once a second source shares it. |
| `quality_rvr` | character(1) | yes |  |  | Roundwood grade after the RVR sorting (A, B, C, D). A new version of a tree inherits it when left empty. |
| `crown_poly` | geometry(MultiPolygon,25832) | yes |  |  | Crown outline for the map, possibly in several parts, in EPSG:25832. crown_boundary is the single polygon in WGS84. |

Constraints: `CHECK (((age_years >= 0) AND (age_years <= 5000)))`; `CHECK ((biomass_kg >= (0)::numeric))`; `CHECK ((carbon_content_kg >= (0)::numeric))`; `CHECK ((crown_base_height_m >= (0)::numeric))`; `CHECK (((crown_base_height_m IS NULL) OR (crown_base_height_m <= height_m)))`; `CHECK (((crown_transparency_percent >= (0)::numeric) AND (crown_transparency_percent <= (100)::numeric)))`; `CHECK (((crown_width_m >= (0)::numeric) AND (crown_width_m <= (100)::numeric)))`; `CHECK (((defoliation_percent >= (0)::numeric) AND (defoliation_percent <= (100)::numeric)))`; `CHECK (((discolouration_percent >= (0)::numeric) AND (discolouration_percent <= (100)::numeric)))`; `CHECK (((health_score >= (0)::numeric) AND (health_score <= (1)::numeric)))`; `CHECK (((height_confidence >= (0)::numeric) AND (height_confidence <= (1)::numeric)))`; `CHECK (((height_m > (0)::numeric) AND (height_m <= (200)::numeric)))`; `CHECK (((lean_angle_deg >= (0)::numeric) AND (lean_angle_deg <= (90)::numeric)))`; `CHECK (((lean_direction_azimuth >= 0) AND (lean_direction_azimuth < 360)))`; `CHECK (((position_confidence >= (0)::numeric) AND (position_confidence <= (1)::numeric)))`; `CHECK ((quality_rvr = ANY (ARRAY['A'::bpchar, 'B'::bpchar, 'C'::bpchar, 'D'::bpchar])))`; `CHECK (((source_attributes IS NULL) OR (jsonb_typeof(source_attributes) = 'object'::text)))`; `CHECK (((source_tree_id IS NULL) OR (campaign_id IS NOT NULL)))`; `CHECK (((species_confidence >= (0)::numeric) AND (species_confidence <= (1)::numeric)))`; `CHECK ((volume_m3 >= (0)::numeric))`; primary key (tree_id).

## sensor

Sensors, their time series, units, sensor-tree links

[`sensor_readings`](#sensorsensor_readings) · [`sensor_tree_links`](#sensorsensor_tree_links) · [`sensor_types`](#sensorsensor_types) · [`sensors`](#sensorsensors) · [`units`](#sensorunits)

### sensor.sensor_readings

Time-series environmental sensor measurements

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `sensor_reading_id` | bigint |  | serial |  |  |
| `sensor_id` | integer |  |  | `sensor.sensors.sensor_id` (cascade) |  |
| `timestamp` | timestamp with time zone |  |  |  |  |
| `value` | numeric(12,4) |  |  |  |  |
| `quality` | character varying(50) | yes |  |  | Data quality flag (good, suspect, bad, missing, calibration) |
| `scenario_id` | integer | yes |  | `shared.scenarios.scenario_id` (set null) | NULL for real readings, references scenario for simulated data |
| `battery_voltage_v` | numeric(4,2) | yes |  |  |  |
| `signal_strength` | numeric(6,2) | yes |  |  | Wireless signal strength in dBm |
| `notes` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |

Constraints: `CHECK (((quality)::text = ANY (ARRAY[('good'::character varying)::text, ('suspect'::character varying)::text, ('bad'::character varying)::text, ('missing'::character varying)::text, ('calibration'::character varying)::text])))`; primary key (sensor_reading_id); unique (sensor_id, timestamp).

### sensor.sensor_tree_links

Links sensors to specific tree records

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `sensor_tree_link_id` | integer |  | serial |  | Surrogate key. Renamed from sensortreelinkid in XRFF-488 -- it was the only primary key in the database not spelled <stem>_id. |
| `sensor_id` | integer |  |  | `sensor.sensors.sensor_id` (cascade) |  |
| `tree_id` | integer |  |  | `trees.trees.tree_id` (cascade) |  |
| `description` | text | yes |  |  |  |
| `start_date` | date | yes |  |  |  |
| `end_date` | date | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |

Constraints: primary key (sensor_tree_link_id); unique (sensor_id, tree_id).

### sensor.sensor_types

Environmental sensor type classifications

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `sensor_type_id` | integer |  | serial |  |  |
| `sensor_type_name` | character varying(100) |  |  |  |  |
| `description` | text | yes |  |  |  |
| `typical_unit` | character varying(50) | yes |  | `sensor.units.unit_name` | Default unit for this sensor type, from sensor.units. NULL where the type has no single natural unit. |
| `typical_range_min` | numeric(12,4) | yes |  |  |  |
| `typical_range_max` | numeric(12,4) | yes |  |  |  |

Constraints: `CHECK (((typical_range_min IS NULL) OR (typical_range_max IS NULL) OR (typical_range_min <= typical_range_max)))`; primary key (sensor_type_id); unique (sensor_type_name).

### sensor.sensors

Sensors and the series they produce, physical or modelled. Most rows are physical installations with an instrument, a serial number and a position. Rows whose `source` names a model or reanalysis (e.g. 'open-meteo') are virtual: one series per location and quantity, no hardware, `serial_number` NULL and no entry in sensor.sensor_tree_links. Discriminate on `source`, never on `sensor_type_id` -- the types are quantities, shared by both kinds.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `sensor_id` | integer |  | serial |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `sensor_type_id` | integer |  |  | `sensor.sensor_types.sensor_type_id` |  |
| `campaign_id` | integer | yes |  | `shared.campaigns.campaign_id` (set null) | Deployment campaign this sensor was installed during |
| `plot_id` | integer | yes |  | `shared.plots.plot_id` (set null) | Named monitoring sub-area (plot) within the location, e.g. douglas_fir_plot. Populated from the location identifier of the external sensor sync; the site is location_id. |
| `sensor_model` | character varying(200) |  |  |  |  |
| `serial_number` | character varying(100) | yes |  |  |  |
| `position` | geometry(Point,4326) |  |  |  | PostGIS point for sensor location in WGS84 |
| `position_original` | geometry | yes |  |  | Original coordinates in source CRS before WGS84 transformation |
| `source_crs` | integer | yes |  |  | EPSG code of original coordinate reference system for position_original |
| `installation_date` | timestamp with time zone |  | `now()` |  |  |
| `installation_height_m` | numeric(5,2) | yes |  |  | Height of sensor installation above ground in meters |
| `decommission_date` | timestamp with time zone | yes |  |  |  |
| `calibration_date` | timestamp with time zone | yes |  |  |  |
| `next_calibration_date` | timestamp with time zone | yes |  |  |  |
| `sampling_interval_seconds` | integer |  |  |  | Frequency of sensor measurements in seconds |
| `unit` | character varying(50) | yes |  | `sensor.units.unit_name` | Canonical unit of this sensor's readings, from sensor.units. ASCII with _ as the divisor; render sensor.units.unit_display instead of this value. |
| `min_value` | numeric(12,4) | yes |  |  |  |
| `max_value` | numeric(12,4) | yes |  |  |  |
| `accuracy` | numeric(8,4) | yes |  |  |  |
| `battery_level_percent` | numeric(5,2) | yes |  |  |  |
| `is_active` | boolean | yes | `true` |  | Whether sensor is currently collecting data |
| `maintenance_notes` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |
| `source` | text | yes |  |  | External system this sensor's data comes from (e.g. 'aquarius'). One of many possible providers. |
| `external_id` | character varying(200) | yes |  |  | Unique identifier for this sensor within its source system (see source). |
| `external_metadata` | jsonb | yes | `'{}'::jsonb` |  | Additional source-specific metadata (raw payload from the provider). |

Constraints: `CHECK (((battery_level_percent >= (0)::numeric) AND (battery_level_percent <= (100)::numeric)))`; `CHECK (((decommission_date IS NULL) OR (decommission_date >= installation_date)))`; `CHECK ((installation_height_m >= (0)::numeric))`; `CHECK (((min_value IS NULL) OR (max_value IS NULL) OR (min_value <= max_value)))`; `CHECK ((sampling_interval_seconds > 0))`; primary key (sensor_id); unique (external_id).

### sensor.units

Canonical physical units for sensor.sensors.unit and sensor.sensor_types.typical_unit. unit_name is ASCII with _ as the divisor so it survives JSON, CSV, R and Unreal DataTable round trips; unit_display is the symbol to render.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `unit_id` | integer |  | serial |  |  |
| `unit_name` | character varying(32) |  |  |  |  |
| `unit_display` | character varying(32) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: primary key (unit_id); unique (unit_name).

## environments

Climate and soil per location, scenario and period

[`environments`](#environmentsenvironments)

### environments.environments

Environmental condition variants derived from sensors, models, or user input

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `environment_id` | integer |  | serial |  | Unique identifier for this environment record |
| `parent_environment_id` | integer | yes |  | `environments.environments.environment_id` (set null) | Parent environment for tracking environmental modifications |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `scenario_id` | integer | yes |  | `shared.scenarios.scenario_id` (set null) |  |
| `variant_type_id` | integer |  |  | `shared.variant_types.variant_type_id` |  |
| `process_id` | integer | yes |  | `shared.processes.process_id` (set null) |  |
| `variant_name` | character varying(300) |  |  |  |  |
| `start_date` | timestamp with time zone | yes |  |  | Start of environmental measurement period |
| `end_date` | timestamp with time zone | yes |  |  | End of environmental measurement period (NULL for ongoing) |
| `avg_temperature_c` | numeric(6,2) | yes |  |  |  |
| `avg_humidity_percent` | numeric(5,2) | yes |  |  |  |
| `total_precipitation_mm` | numeric(8,2) | yes |  |  |  |
| `avg_global_radiation_w_m2` | numeric(8,2) | yes |  |  | Average global radiation in W/m² |
| `avg_co2_ppm` | numeric(7,2) | yes |  |  |  |
| `avg_wind_speed_ms` | numeric(6,2) | yes |  |  |  |
| `dominant_wind_direction_deg` | numeric(5,2) | yes |  |  |  |
| `avg_soil_moisture_percent` | numeric(5,2) | yes |  |  |  |
| `avg_soil_temperature_c` | numeric(6,2) | yes |  |  |  |
| `soil_ph` | numeric(4,2) | yes |  |  |  |
| `nutrient_nitrogen_mg_kg` | numeric(8,2) | yes |  |  |  |
| `nutrient_phosphorus_mg_kg` | numeric(8,2) | yes |  |  |  |
| `nutrient_potassium_mg_kg` | numeric(8,2) | yes |  |  |  |
| `stress_factor` | numeric(3,2) | yes |  |  | Environmental stress index (0=optimal, 1=severe stress) |
| `description` | text | yes |  |  |  |
| `research_notes` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK (((avg_co2_ppm >= (200)::numeric) AND (avg_co2_ppm <= (2000)::numeric)))`; `CHECK ((avg_global_radiation_w_m2 >= (0)::numeric))`; `CHECK (((avg_humidity_percent >= (0)::numeric) AND (avg_humidity_percent <= (100)::numeric)))`; `CHECK (((avg_soil_moisture_percent >= (0)::numeric) AND (avg_soil_moisture_percent <= (100)::numeric)))`; `CHECK (((avg_soil_temperature_c >= ('-20'::integer)::numeric) AND (avg_soil_temperature_c <= (40)::numeric)))`; `CHECK (((avg_temperature_c >= ('-50'::integer)::numeric) AND (avg_temperature_c <= (60)::numeric)))`; `CHECK (((avg_wind_speed_ms >= (0)::numeric) AND (avg_wind_speed_ms <= (100)::numeric)))`; `CHECK (((dominant_wind_direction_deg >= (0)::numeric) AND (dominant_wind_direction_deg < (360)::numeric)))`; `CHECK (((end_date IS NULL) OR (start_date IS NULL) OR (end_date >= start_date)))`; `CHECK ((nutrient_nitrogen_mg_kg >= (0)::numeric))`; `CHECK ((nutrient_phosphorus_mg_kg >= (0)::numeric))`; `CHECK ((nutrient_potassium_mg_kg >= (0)::numeric))`; `CHECK (((soil_ph >= (3)::numeric) AND (soil_ph <= (10)::numeric)))`; `CHECK (((stress_factor >= (0)::numeric) AND (stress_factor <= (1)::numeric)))`; `CHECK ((total_precipitation_mm >= (0)::numeric))`; primary key (environment_id).

## point_clouds

Point clouds and scanners

[`point_clouds`](#point_cloudspoint_clouds) · [`scanner_types`](#point_cloudsscanner_types) · [`scanners`](#point_cloudsscanners)

### point_clouds.point_clouds

LiDAR point cloud variants - original scans and processed results

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `point_cloud_id` | integer |  | serial |  | Unique identifier for this point cloud record |
| `parent_point_cloud_id` | integer | yes |  | `point_clouds.point_clouds.point_cloud_id` (set null) | Parent point cloud for processing lineage tracking |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `scenario_id` | integer | yes |  | `shared.scenarios.scenario_id` (set null) |  |
| `variant_type_id` | integer |  |  | `shared.variant_types.variant_type_id` |  |
| `process_id` | integer | yes |  | `shared.processes.process_id` (set null) |  |
| `campaign_id` | integer | yes |  | `shared.campaigns.campaign_id` (set null) | Data collection campaign this scan belongs to |
| `scanner_id` | integer | yes |  | `point_clouds.scanners.scanner_id` (set null) | Physical scanner hardware used for this scan |
| `variant_name` | character varying(300) |  |  |  |  |
| `scan_date` | timestamp with time zone | yes |  |  |  |
| `sensor_model` | character varying(200) | yes |  |  |  |
| `source_crs` | integer | yes |  |  | EPSG code of original coordinate reference system |
| `platform_type` | character varying(50) | yes |  |  | Scanning platform: terrestrial, aerial, mobile, UAV |
| `scan_bounds` | geometry(Polygon,4326) | yes |  |  | PostGIS polygon defining point cloud coverage area in WGS84 |
| `file_path` | text |  |  |  | S3 URI to point cloud file (e.g., s3://bucket-name/path/file.las) |
| `flight_altitude_m` | numeric(8,2) | yes |  |  | Flight altitude above ground in meters (for aerial/UAV) |
| `flight_speed_ms` | numeric(6,2) | yes |  |  | Platform speed during scanning in m/s |
| `scan_angle_deg` | numeric(5,2) | yes |  |  | Scanner field of view angle in degrees |
| `overlap_percent` | numeric(5,2) | yes |  |  | Swath overlap percentage (for aerial scans) |
| `point_count` | bigint | yes |  |  |  |
| `point_density_per_m2` | numeric(10,2) | yes |  |  | Average point density in points per square meter |
| `file_size_mb` | numeric(12,2) | yes |  |  |  |
| `processing_status` | character varying(50) | yes |  |  | NULL for original scans, status for processed variants |
| `processing_progress` | numeric(5,2) | yes |  |  | Processing completion percentage (0-100) |
| `error_message` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK ((file_path ~ '^s3://[a-z0-9][a-z0-9\-]*[a-z0-9]/.*\.(las|laz|ply)$'::text))`; `CHECK ((file_size_mb >= (0)::numeric))`; `CHECK ((flight_altitude_m > (0)::numeric))`; `CHECK ((flight_speed_ms >= (0)::numeric))`; `CHECK (((overlap_percent >= (0)::numeric) AND (overlap_percent <= (100)::numeric)))`; `CHECK (((platform_type)::text = ANY (ARRAY[('terrestrial'::character varying)::text, ('aerial'::character varying)::text, ('mobile'::character varying)::text, ('UAV'::character varying)::text])))`; `CHECK ((point_count >= 0))`; `CHECK ((point_density_per_m2 >= (0)::numeric))`; `CHECK (((processing_progress >= (0)::numeric) AND (processing_progress <= (100)::numeric)))`; `CHECK (((processing_status)::text = ANY (ARRAY[('pending'::character varying)::text, ('processing'::character varying)::text, ('completed'::character varying)::text, ('failed'::character varying)::text, ('cancelled'::character varying)::text])))`; `CHECK (((scan_angle_deg >= (0)::numeric) AND (scan_angle_deg <= (360)::numeric)))`; primary key (point_cloud_id).

### point_clouds.scanner_types

LiDAR scanner type classifications and manufacturers

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `scanner_type_id` | integer |  | serial |  |  |
| `scanner_type_name` | character varying(100) |  |  |  | Scanner type name (e.g., Terrestrial_TLS, Aerial_ALS, Mobile_MLS, UAV_ULS) |
| `manufacturer` | character varying(200) | yes |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: primary key (scanner_type_id); unique (scanner_type_name).

### point_clouds.scanners

Individual LiDAR scanner hardware instances

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `scanner_id` | integer |  | serial |  |  |
| `scanner_type_id` | integer |  |  | `point_clouds.scanner_types.scanner_type_id` |  |
| `serial_number` | character varying(100) | yes |  |  | Unique hardware serial number |
| `acquisition_date` | date | yes |  |  | Date scanner was acquired |
| `calibration_date` | date | yes |  |  | Last calibration date |
| `notes` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |

Constraints: primary key (scanner_id); unique (serial_number).

## imagery

Images

[`deadwood_polygons`](#imagerydeadwood_polygons) · [`images`](#imageryimages) · [`ortho_analyses`](#imageryortho_analyses) · [`orthophotos`](#imageryorthophotos)

### imagery.deadwood_polygons

Dead wood segmented from an orthophoto. Remote sensing output; pieces measured on the ground are in forest_floor.deadwood.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `deadwood_polygon_id` | bigint |  | serial |  |  |
| `ortho_analysis_id` | integer |  |  | `imagery.ortho_analyses.ortho_analysis_id` (cascade) |  |
| `geom` | geometry(MultiPolygon,4326) |  |  |  | Polygon in WGS84 (EPSG:4326) |
| `confidence` | real | yes |  |  | Confidence reported by the model |
| `area_m2` | double precision | yes |  |  | Area in square meters, computed on import |
| `source_attributes` | jsonb | yes |  |  | Remaining attributes of the imported file |

Constraints: primary key (deadwood_polygon_id).

### imagery.images

Aerial and ground-based imagery with spatial metadata and camera parameters

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `image_id` | integer |  | serial |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `plot_id` | integer | yes |  | `shared.plots.plot_id` (set null) |  |
| `campaign_id` | integer | yes |  | `shared.campaigns.campaign_id` (set null) |  |
| `capture_date` | timestamp with time zone | yes |  |  |  |
| `file_path` | text |  |  |  | Path or URI to image file |
| `file_format` | character varying(20) | yes |  |  | Image file format (jpg, png, tiff, raw, geotiff) |
| `resolution_px` | character varying(50) | yes |  |  | Image resolution in pixels (e.g., 4000x3000) |
| `camera_model` | character varying(200) | yes |  |  |  |
| `position` | geometry(Point,4326) | yes |  |  | Camera position in WGS84 (EPSG:4326) |
| `altitude_m` | numeric(8,2) | yes |  |  | Camera altitude above ground in meters |
| `heading_deg` | numeric(5,2) | yes |  |  | Camera heading in degrees (0=North, clockwise) |
| `pitch_deg` | numeric(5,2) | yes |  |  | Camera pitch angle (-90 to 90 degrees) |
| `roll_deg` | numeric(5,2) | yes |  |  | Camera roll angle (-180 to 180 degrees) |
| `ground_sample_distance_cm` | numeric(8,4) | yes |  |  | Ground sample distance in centimeters per pixel |
| `description` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK (((file_format)::text = ANY (ARRAY[('jpg'::character varying)::text, ('png'::character varying)::text, ('tiff'::character varying)::text, ('raw'::character varying)::text, ('geotiff'::character varying)::text])))`; `CHECK ((ground_sample_distance_cm > (0)::numeric))`; `CHECK (((heading_deg >= (0)::numeric) AND (heading_deg < (360)::numeric)))`; `CHECK (((pitch_deg >= ('-90'::integer)::numeric) AND (pitch_deg <= (90)::numeric)))`; `CHECK (((roll_deg >= ('-180'::integer)::numeric) AND (roll_deg <= (180)::numeric)))`; primary key (image_id).

### imagery.ortho_analyses

One analysis run on an orthophoto, e.g. dead wood segmentation from deadtrees.earth

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `ortho_analysis_id` | integer |  | serial |  |  |
| `orthophoto_id` | integer |  |  | `imagery.orthophotos.orthophoto_id` (cascade) |  |
| `analysis_type` | text |  | `'deadwood'::text` |  | Kind of analysis |
| `source` | text |  | `'deadtrees.earth'::text` |  | Who produced the result |
| `model` | text | yes |  |  | Model or method used |
| `run_date` | date | yes |  |  | Date of the analysis run |
| `source_file` | text | yes |  |  | File the result was imported from |
| `source_crs` | text | yes |  |  | Coordinate reference system of the imported file |
| `n_features` | integer | yes |  |  | Number of polygons imported |
| `area_ha` | numeric(12,4) | yes |  |  | Total polygon area in hectares |
| `coverage_pct` | numeric(5,2) | yes |  |  | Share of the polygon area inside the orthophoto bbox. Below 100 the file may not belong to this image. |
| `is_active` | boolean |  | `true` |  | Whether the analysis is offered in the app |
| `notes` | text | yes |  |  |  |
| `created_at` | timestamp with time zone |  | `now()` |  |  |
| `updated_at` | timestamp with time zone |  | `now()` |  |  |
| `created_by` | text | yes |  |  |  |
| `updated_by` | text | yes |  |  |  |

Constraints: `CHECK ((analysis_type = 'deadwood'::text))`; `CHECK (((coverage_pct >= (0)::numeric) AND (coverage_pct <= (100)::numeric)))`; primary key (ortho_analysis_id).

### imagery.orthophotos

Drone orthophotos selectable as a map layer. Catalog only: the rasters are Cloud Optimized GeoTIFFs served by TiTiler.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `orthophoto_id` | integer |  | serial |  |  |
| `location_id` | integer | yes |  | `shared.locations.location_id` (set null) |  |
| `campaign_id` | integer | yes |  | `shared.campaigns.campaign_id` | Campaign the flight belongs to; decides who may read it, as on imagery.images |
| `flight_date` | date | yes |  |  | Date of the flight |
| `camera_model` | text | yes |  |  | Camera or sensor used |
| `ground_sample_distance_cm` | numeric(6,2) | yes |  |  | Ground sample distance in centimeters per pixel |
| `tile_url` | text |  |  |  | XYZ tile template with {z}/{x}/{y}; the browser requests tiles from this address directly |
| `min_zoom` | integer |  | `10` |  | Lowest zoom level the layer is shown at |
| `max_native_zoom` | integer |  | `22` |  | Highest zoom level the COG resolves; above it tiles are scaled up |
| `attribution` | text | yes |  |  | Attribution shown on the map |
| `is_active` | boolean |  | `true` |  | Whether the flight is offered in the app |
| `bbox` | geometry(Polygon,4326) | yes |  |  | Extent of the image in WGS84 (EPSG:4326) |
| `created_at` | timestamp with time zone |  | `now()` |  |  |
| `updated_at` | timestamp with time zone |  | `now()` |  |  |
| `created_by` | text | yes |  |  |  |
| `updated_by` | text | yes |  |  |  |

Constraints: primary key (orthophoto_id).

## forest_floor

Plot-level dead wood and ground vegetation surveys

[`deadwood`](#forest_floordeadwood) · [`ground_vegetation`](#forest_floorground_vegetation) · [`regeneration`](#forest_floorregeneration)

### forest_floor.deadwood

Dead wood inventory including standing dead, fallen logs, stumps, and branches

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `deadwood_id` | integer |  | serial |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `plot_id` | integer | yes |  | `shared.plots.plot_id` (set null) |  |
| `tree_id` | integer | yes |  | `trees.trees.tree_id` (set null) | Optional link to known dead tree record |
| `taxon_id` | integer | yes |  | `shared.taxa.taxon_id` (set null) |  |
| `wood_type` | character varying(50) |  |  |  | Type of dead wood: standing, fallen, stump, or branch |
| `length_m` | numeric(6,2) | yes |  |  |  |
| `diameter_cm` | numeric(6,2) | yes |  |  | Diameter in centimetres: at the base (thick end) for lying pieces and stumps, at breast height for standing dead trees. |
| `decay_class` | integer | yes |  |  | Decay stage from 1 (fresh) to 5 (fully decomposed) |
| `volume_m3` | numeric(10,3) | yes |  |  |  |
| `position` | geometry(Point,4326) | yes |  |  |  |
| `measurement_date` | date | yes |  |  |  |
| `notes` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `campaign_id` | integer | yes |  | `shared.campaigns.campaign_id` (set null) | Data collection campaign (dataset) this record belongs to; decides who may read it (access levels). |
| `geom` | geometry(Geometry,4326) | yes |  |  | The piece as measured, any geometry in WGS84: a line for a lying piece, a point for a stump. position stays the representative point. |
| `diameter_top_cm` | numeric(6,2) | yes |  |  | Diameter at the thin end of a lying piece, in centimetres. |
| `void_diameter_cm` | numeric(6,2) | yes |  |  | Diameter of the hollow core, in centimetres (NSW coarseWoodyDebrisVoidSpace). 0 = solid. |
| `source_deadwood_id` | text | yes |  |  | The producer's own identifier of this piece. Unique per campaign; requires campaign_id. |
| `source_attributes` | jsonb | yes |  |  | Protocol codes without a column of their own, as a JSON object keyed by the source's column names (e.g. the raw typology). |

Constraints: `CHECK (((decay_class >= 1) AND (decay_class <= 5)))`; `CHECK ((diameter_cm > (0)::numeric))`; `CHECK ((diameter_top_cm > (0)::numeric))`; `CHECK ((length_m > (0)::numeric))`; `CHECK (((source_attributes IS NULL) OR (jsonb_typeof(source_attributes) = 'object'::text)))`; `CHECK (((source_deadwood_id IS NULL) OR (campaign_id IS NOT NULL)))`; `CHECK ((void_diameter_cm >= (0)::numeric))`; `CHECK ((volume_m3 >= (0)::numeric))`; `CHECK (((wood_type)::text = ANY (ARRAY[('standing'::character varying)::text, ('fallen'::character varying)::text, ('stump'::character varying)::text, ('branch'::character varying)::text])))`; primary key (deadwood_id).

### forest_floor.ground_vegetation

Ground vegetation survey records by plot and layer

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `ground_vegetation_id` | integer |  | serial |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `plot_id` | integer | yes |  | `shared.plots.plot_id` (set null) |  |
| `species_name` | character varying(200) | yes |  |  | Name as recorded. taxon_id holds the resolved taxon. |
| `cover_percent` | numeric(5,2) | yes |  |  | Estimated cover percentage (0-100) |
| `height_cm` | numeric(6,2) | yes |  |  |  |
| `layer` | character varying(50) | yes |  |  | Vegetation layer: herb, shrub, moss, litter, fern, grass |
| `measurement_date` | date | yes |  |  |  |
| `notes` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `campaign_id` | integer | yes |  | `shared.campaigns.campaign_id` (set null) | Data collection campaign (dataset) this record belongs to; decides who may read it (access levels). |
| `taxon_id` | integer | yes |  | `shared.taxa.taxon_id` (set null) | Taxon of the record, resolved from species_name on insert; NULL when the name is not in shared.taxa. |

Constraints: `CHECK (((cover_percent >= (0)::numeric) AND (cover_percent <= (100)::numeric)))`; `CHECK ((height_cm >= (0)::numeric))`; `CHECK (((layer)::text = ANY (ARRAY[('herb'::character varying)::text, ('shrub'::character varying)::text, ('moss'::character varying)::text, ('litter'::character varying)::text, ('fern'::character varying)::text, ('grass'::character varying)::text])))`; primary key (ground_vegetation_id).

### forest_floor.regeneration

Regeneration tallies: live and dead counts per species and size class on a survey area within a plot (survey_area_m2, else the plot's area). See public.regeneration_per_ha. Size classes follow the protocol of the plot's sampling design.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `regeneration_id` | integer |  | serial |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `plot_id` | integer | yes |  | `shared.plots.plot_id` (set null) | The plot the tally was made in. The survey area is survey_area_m2, else the plot's area_m2 (or the nearest enclosing plot's). |
| `campaign_id` | integer | yes |  | `shared.campaigns.campaign_id` (set null) |  |
| `taxon_id` | integer | yes |  | `shared.taxa.taxon_id` (set null) |  |
| `size_class` | character varying(20) |  |  |  | seedling \| sapling, as the protocol defines them (e.g. Pathfinder: seedlings on 12 x 12 m, saplings on 0.01 ha). |
| `live_count` | integer |  | `0` |  | Live individuals counted. |
| `dead_count` | integer |  | `0` |  | Dead individuals counted. |
| `mean_height_m` | numeric(5,2) | yes |  |  | Mean height of the counted individuals, when recorded. |
| `position` | geometry(Point,4326) | yes |  |  | Where the tally was made, when recorded (subplot centre or measured point). |
| `measurement_date` | date | yes |  |  |  |
| `source_regeneration_id` | text | yes |  |  | The producer's own identifier of this tally. Unique per campaign; requires campaign_id. |
| `source_attributes` | jsonb | yes |  |  | Protocol codes without a column of their own, as a JSON object keyed by the source's column names (e.g. the raw species name). |
| `notes` | text | yes |  |  |  |
| `created_at` | timestamp with time zone | yes | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |
| `updated_by` | character varying(200) | yes |  |  |  |
| `survey_area_m2` | numeric(10,2) | yes |  |  | Area the tally was counted on, in m2 (e.g. Pathfinder saplings: 100 m2 within the 0.25 ha plot). NULL = the whole plot's resolved area. Not a plot of its own: a plot with its own area would count as a tree sample unit. |

Constraints: `CHECK ((dead_count >= 0))`; `CHECK ((live_count >= 0))`; `CHECK ((mean_height_m >= (0)::numeric))`; `CHECK (((size_class)::text = ANY ((ARRAY['seedling'::character varying, 'sapling'::character varying])::text[])))`; `CHECK (((source_attributes IS NULL) OR (jsonb_typeof(source_attributes) = 'object'::text)))`; `CHECK (((source_regeneration_id IS NULL) OR (campaign_id IS NOT NULL)))`; `CHECK ((survey_area_m2 > (0)::numeric))`; primary key (regeneration_id).

## biodiversity

Site checklists of recorded taxa (GBIF, Natura 2000)

[`site_checklists`](#biodiversitysite_checklists)

### biodiversity.site_checklists

Taxa recorded at or near a site, aggregated from an external source (GBIF occurrences within radius_m, or a Natura 2000 standard data form). Raw records stay at the source; source_query and process_id say how to rebuild and cite the list.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `site_checklist_id` | integer |  | serial |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) |  |
| `radius_m` | integer |  |  |  | Search radius around the location's center_point in metres. For natura2000 rows: distance to the Natura 2000 site the list comes from. |
| `source` | character varying(20) |  |  |  |  |
| `source_taxon_key` | bigint | yes |  |  | Taxon key in the source: the GBIF backbone usageKey for gbif rows. |
| `taxon_id` | integer | yes |  | `shared.taxa.taxon_id` (set null) | shared.taxa row of the taxon where one exists (matched on GBIF key, then scientific name); NULL otherwise. |
| `scientific_name` | text |  |  |  |  |
| `taxon_rank` | character varying(20) | yes |  |  |  |
| `kingdom` | character varying(60) | yes |  |  |  |
| `phylum` | character varying(60) | yes |  |  |  |
| `class_name` | character varying(60) | yes |  |  | Class (GBIF backbone), e.g. Aves, Insecta, Magnoliopsida. |
| `order_name` | character varying(60) | yes |  |  |  |
| `family` | character varying(60) | yes |  |  |  |
| `genus` | character varying(60) | yes |  |  |  |
| `record_count` | integer | yes |  |  | Number of source records behind the entry (gbif: occurrences that passed the query's filters). |
| `first_year` | smallint | yes |  |  |  |
| `last_year` | smallint | yes |  |  |  |
| `licences` | text[] | yes |  |  | Distinct licences of the underlying records (CC0-1.0, CC-BY-4.0, CC-BY-NC-4.0). A list that mixes in CC-BY-NC is not free for commercial reuse. |
| `process_id` | integer |  |  | `shared.processes.process_id` |  |
| `source_query` | text | yes |  |  | The query that produced the list (e.g. the GBIF occurrence search URL with its filters), as run on fetched_at. |
| `fetched_at` | date |  | `CURRENT_DATE` |  |  |

Constraints: `CHECK (((first_year IS NULL) OR (last_year IS NULL) OR (first_year <= last_year)))`; `CHECK ((radius_m > 0))`; `CHECK ((record_count >= 0))`; `CHECK (((source)::text = ANY ((ARRAY['gbif'::character varying, 'natura2000'::character varying])::text[])))`; primary key (site_checklist_id); unique (location_id, radius_m, source, scientific_name).

## management

Planning areas, planning variants (plans), drawn features, tree marks, plan locks

[`areas`](#managementareas) · [`feature_types`](#managementfeature_types) · [`features`](#managementfeatures) · [`plan_locks`](#managementplan_locks) · [`planning_locations`](#managementplanning_locations) · [`plans`](#managementplans) · [`thinning_parameters`](#managementthinning_parameters) · [`tree_marks`](#managementtree_marks)

### management.areas

Management area: a reference polygon drawn by a user, on one site.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `area_id` | integer |  | identity |  |  |
| `location_id` | integer |  |  | `shared.locations.location_id` |  |
| `geom` | geometry(Polygon,4326) |  |  |  |  |
| `description` | text | yes |  |  |  |
| `created_at` | timestamp with time zone |  | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: primary key (area_id).

### management.feature_types

Kinds of features drawn in a plan. Fixed ids, read by the Shiny app.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `feature_type_id` | smallint |  |  |  |  |
| `feature_type_name` | character varying(100) |  |  |  |  |
| `description` | text | yes |  |  |  |

Constraints: primary key (feature_type_id); unique (feature_type_name).

### management.features

Areas and lines drawn in a plan: skid roads, windthrow/biotic damage polygons, crop-tree buffers.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `feature_id` | integer |  | identity |  |  |
| `plan_id` | integer |  |  | `management.plans.plan_id` (cascade) |  |
| `feature_type_id` | smallint |  |  | `management.feature_types.feature_type_id` |  |
| `skid_width_m` | double precision | yes |  |  |  |
| `skid_distance_m` | double precision | yes |  |  |  |
| `geom` | geometry(Geometry,4326) |  |  |  |  |
| `description` | text | yes |  |  |  |
| `created_at` | timestamp with time zone |  | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: primary key (feature_id).

### management.plan_locks

Check-out lock per plan, held by the editing session. Taken, refreshed and released through management.plan_lock_acquire/_heartbeat/_release.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `plan_id` | integer |  |  | `management.plans.plan_id` (cascade) |  |
| `locked_by` | character varying(200) |  |  |  | auth.uid() of the holder; for a caller without a user token, the name it passed. |
| `session_id` | text |  |  |  |  |
| `locked_at` | timestamp with time zone |  | `now()` |  |  |
| `heartbeat_at` | timestamp with time zone |  | `now()` |  |  |

Constraints: primary key (plan_id).

### management.planning_locations

Stands offered in the planning app; the app shows only these. One row per stand, managed by curators.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `location_id` | integer |  |  | `shared.locations.location_id` (cascade) | Stand offered in the planning app |
| `created_at` | timestamp with time zone |  | `now()` |  | When the stand was added to the app |
| `created_by` | text | yes | `(auth.uid())::text` |  | User who added the stand (auth.uid) |

Constraints: primary key (location_id).

### management.plans

Planning variant ("plan") of a management area.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `plan_id` | integer |  | identity |  |  |
| `area_id` | integer |  |  | `management.areas.area_id` (cascade) |  |
| `base_variant_id` | integer |  |  | `shared.variants.variant_id` | shared.variants row whose trees the plan was made on. Same site as the area. |
| `scenario_id` | integer | yes |  | `shared.scenarios.scenario_id` | Optional shared.scenarios row the plan works towards (e.g. crop_tree_thinning). Same site as the area. |
| `description` | text | yes |  |  |  |
| `state` | character varying(20) |  | `'open'::character varying` |  | open: being planned, marks show in v_thinning_open. applied: management.apply_plan recorded the harvest; only apply_plan sets it. Several applied plans of one area are allowed. |
| `is_published` | boolean |  | `false` |  | An open plan shown to everyone (e.g. in Unreal). Unpublished open plans are drafts, visible to contributors only. |
| `post_harvest_variant_id` | integer | yes |  | `shared.variants.variant_id` (set null) | shared.variants row apply_plan wrote: the base variant's trees without the harvested ones (start state of a per-plan SILVA run). |
| `created_at` | timestamp with time zone |  | `now()` |  |  |
| `updated_at` | timestamp with time zone | yes |  |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK (((state)::text = ANY ((ARRAY['open'::character varying, 'applied'::character varying])::text[])))`; primary key (plan_id).

### management.thinning_parameters

Parameters of the thinning run per plan (target diameter per species, upper storey, Hegyi factor, quality classes), so a saved thinning can be reopened with the values it was computed with.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `plan_id` | integer |  |  | `management.plans.plan_id` (cascade) |  |
| `params` | jsonb |  |  |  |  |
| `created_at` | timestamp with time zone |  | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: primary key (plan_id).

### management.tree_marks

Crop trees and removal marks per plan. A mark never changes the tree; it takes effect when the harvest is recorded.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `plan_id` | integer |  |  | `management.plans.plan_id` (cascade) |  |
| `tree_entity_id` | uuid |  |  |  | trees.trees.tree_entity_id: the tree across all its versions. Must exist in the plan's base variant. |
| `role` | text |  |  |  | crop_tree = crop tree (Zukunftsbaum), stays and is favoured; removal = marked for removal; habitat_tree = kept for good as a habitat tree. apply_plan never harvests a crop or habitat tree. |
| `crop_tree_entity_id` | uuid | yes |  |  |  |
| `quality_rvr` | character(1) | yes |  |  |  |
| `dbh_cm` | double precision | yes |  |  |  |
| `df24_group` | text | yes |  |  |  |
| `target_dbh_cm` | double precision | yes |  |  |  |
| `spacing_radius_m` | double precision | yes |  |  |  |
| `hegyi_index` | double precision | yes |  |  |  |
| `hegyi_share` | double precision | yes |  |  |  |
| `created_at` | timestamp with time zone |  | `now()` |  |  |
| `created_by` | character varying(200) | yes |  |  |  |

Constraints: `CHECK ((role = ANY (ARRAY['crop_tree'::text, 'removal'::text, 'habitat_tree'::text])))`; primary key (plan_id, tree_entity_id).

## field

Field surveys uploaded from QField, merged into trees by a trigger

[`tree_surveys`](#fieldtree_surveys)

### field.tree_surveys

Tree surveys from QField, insert-only. A trigger merges each row three-way (seen base_*, current DB state, surveyed value) and records the outcome in state/message/result_tree_id.

| Column | Type | Null | Default | References | Description |
|---|---|---|---|---|---|
| `survey_uuid` | uuid |  | `gen_random_uuid()` |  |  |
| `mode` | text |  | `'measurement'::text` |  |  |
| `tree_entity_id` | uuid | yes |  |  |  |
| `campaign_id` | integer | yes |  |  |  |
| `base_tree_id` | integer | yes |  |  |  |
| `base_species_id` | integer | yes |  |  |  |
| `base_dbh_cm` | numeric(6,2) | yes |  |  |  |
| `base_height_m` | numeric(6,2) | yes |  |  |  |
| `base_tree_status_id` | integer | yes |  |  |  |
| `base_quality_rvr` | character(1) | yes |  |  |  |
| `base_position` | geometry(Point,4326) | yes |  |  |  |
| `species_id` | integer | yes |  |  |  |
| `dbh_cm` | numeric(6,2) | yes |  |  |  |
| `height_m` | numeric(6,2) | yes |  |  |  |
| `tree_status_id` | integer | yes |  |  |  |
| `quality_rvr` | character(1) | yes |  |  |  |
| `position` | geometry(Point,4326) | yes |  |  |  |
| `field_notes` | text | yes |  |  |  |
| `surveyed_at` | timestamp with time zone |  | `now()` |  |  |
| `surveyed_by` | character varying(200) | yes |  |  |  |
| `device` | text | yes |  |  |  |
| `state` | text | yes |  |  |  |
| `message` | text | yes |  |  |  |
| `result_tree_id` | integer | yes |  |  |  |
| `processed_at` | timestamp with time zone | yes |  |  |  |

Constraints: primary key (survey_uuid).

## Views

### Views in the domain schemas

| View | Description |
|---|---|
| `environments.active_environments` | Currently active environment variants with location and scenario context |
| `environments.location_environment_summary` | Summary statistics of environmental conditions by location |
| `field.v_trees_current` | Trees for QField, harvested ones included and marked (is_harvested). The attribute columns are the base_* values of a survey. |
| `imagery.v_deadwood` | Dead wood polygons of active analyses, with their orthophoto. |
| `imagery.v_ortho_analyses` | Active analyses per orthophoto, newest first. |
| `imagery.v_orthophotos` | Active orthophotos for the map, newest first, with the site name and the bbox as four numbers. |
| `management.v_plan_locks` | Current plan locks; is_stale = heartbeat older than 10 minutes, so the lock can be taken over. |
| `management.v_thinning_open` | Marks of plans not yet applied, with the position of each tree in the plan's base variant. Harvested trees drop out. |
| `point_clouds.processing_lineage` | Recursive view showing point cloud processing lineage and depth |
| `sensor.active_sensors_status` | Active sensors with their latest reading information |
| `sensor.sensor_tree_view` | View showing relationships between sensors and trees with detailed information |
| `shared.plot_inclusion` | Every plot with its resolved sampling design and inclusion area (its own, else the nearest enclosing plot's), the design's minimum DBH, whether the design has inclusion rules, and the sample unit its trees belong to. The set-based equivalent of shared.sample_unit_id() and the resolution in shared.expansion_factor_ha(). |
| `shared.recent_changes` | Unified view of recent changes across all audited tables |
| `shared.user_activity_summary` | Summary of user activity and change patterns |
| `shared.v_locations_overview` | Sites with soil, climate and counts. tree_count counts trees (tree_entity_id), not their versions; a row without an entity counts as one tree. |
| `trees.trees_with_metrics` | Trees with computed metrics (basal area, crown volume, stem count) |
| `trees.v_tree_change_conflicts` | Review list: changes contested by a field survey, and surveys that contradict a newer measurement. |
| `trees.v_trees_current` | Current state of every tree, harvested ones included: the newest measured row, with the changes in force from trees.tree_changes laid over it per attribute. tree_id is the measured row the changes rest on. |
| `trees.v_trees_full` | Every tree row of every variant with species, status, site and main stem. |
| `trees.v_trees_geojson` | Every tree row of every variant, position as GeoJSON, for export. |
| `trees.v_trees_latest` | Current state without harvested trees: trees.v_trees_current minus harvested. Simulated, model and XR-edited rows do not count as measured; changes in trees.tree_changes do. |

### Public API views

The REST API (`/rest/v1/<name>`). Their columns, live: `GET /rest/v1/` (OpenAPI), or the
portal's API page.

| View | Description |
|---|---|
| `attribute_provenance` | Where every acquired shared.locations value came from, with the name, version and citation of the source resolved from shared.processes. |
| `axis_structures` | Public API view for axis structures lookup table |
| `branch_elongation_habits` | Public API view for branch elongation habits lookup table |
| `campaigns` | Public API view for data collection campaigns |
| `climate_pathways` | Climate axis of scenarios: id + name + label. 0 = historical (observed climatology held constant), 1..3 = CMIP6 SSPs. |
| `crown_architectures` | Public API view for crown architectures lookup table |
| `crown_classes` | Public API view for crown classes (competitive/social position) lookup table |
| `crown_foliage_profiles` | Public API view for crown foliage density/distribution profiles |
| `crown_shapes` | Public API view for crown shapes lookup table |
| `current_entity_matches` | The one current decision per observation, with the observation's location, campaign and tree row. |
| `damage_agents` | Public API view for damage agents lookup table |
| `data_source_types` | Data source type classifications (field, lidar, photogrammetry, estimated, simulated) |
| `deadwood` | Public API view for dead wood inventory |
| `deadwood_polygons` | Dead wood segmented from orthophotos (imagery.deadwood_polygons). |
| `disturbance_events` | Public API view for natural disturbance events |
| `entity_matches` | Every re-identification decision, superseded ones included. Writable by contributors; revise by inserting a decision that supersedes the current one. |
| `environments` | Public API view for environments table |
| `field_trees` |  |
| `geometric_crown_solids` | Public API view for geometric crown solids lookup table |
| `ground_vegetation` | Public API view for ground vegetation surveys |
| `growth_forms` | Public API view for growth forms lookup table |
| `growth_orientations` | Public API view for growth orientations lookup table |
| `growth_simulations` | Flat view of growth simulation projections with scenario and species names resolved. Filter by scenario_name + projection_year to get a full forest state for UE Time Machine. |
| `images` | Public API view for imagery table |
| `inclusion_rules` | Inclusion rules per sampling design: fixed radius or angle count by DBH range. |
| `job_status` | Every job the caller is allowed to see -- their own, or all of them for a curator. Omits claimed_by and next_attempt_at, which are the runner's bookkeeping rather than the submitter's answer. An anon caller matches no policy and so reads an empty list. |
| `location_soil` | Public API view: the soil map unit of each location with its described properties (shared.soil_map_units). |
| `locations` | Public API view for locations reference table |
| `management_areas` | Management areas (management.areas). |
| `management_events` | Public API view for forest management events |
| `management_events_trees` | Trees affected by management events (shared.management_events_trees). |
| `management_feature_types` | Kinds of drawn features (management.feature_types). |
| `management_features` | Features drawn in a plan (management.features). |
| `management_plan_locks` | Current plan locks (management.v_plan_locks). Read-only; lock through the plan_lock_* functions. |
| `management_plans` | Planning variants of management areas (management.plans). |
| `management_regimes` | Management axis of scenarios: id + name + description + the silvaR thinning preset (silva_rules). Regime 0 holds no trees. |
| `management_thinning_open` | Open marks with tree positions (management.v_thinning_open). Read-only. |
| `management_thinning_parameters` | Thinning run parameters per plan (management.thinning_parameters). |
| `management_tree_marks` | Crop-tree and removal marks per plan (management.tree_marks). |
| `observations` | Trees as detected or measured by one campaign, the input of re-identification. Writable by contributors. |
| `ortho_analyses` | Analysis runs on orthophotos (imagery.ortho_analyses). |
| `orthophotos` | Drone orthophoto catalog (imagery.orthophotos). |
| `phanerophyte_height_classes` | Public API view for phanerophyte height classes lookup table |
| `phenology_observations` | Public API view for tree phenology observations |
| `plot_summaries` | Per sample unit (plot, or the census plot of a fully mapped site), variant and species: living trees per hectare and their basal area, volume, biomass and carbon per hectare, each tree weighted by its expansion factor. A value is NULL when a counted tree lacks it. Sum over species for the all-species value. Filter on variant_id. |
| `plots` | Public API view for sub-plot divisions within locations |
| `point_clouds` | Public API view for point clouds table |
| `qsms` | Public API view for QSM reconstructions |
| `regeneration` | Regeneration tallies: live and dead counts per species and size class on a plot or subplot. Writable by contributors. |
| `regeneration_per_ha` | Regeneration per hectare: each tally's counts divided by its survey area (survey_area_m2, else the plot's area_m2 or the nearest enclosing plot's). NULL per-hectare values where no area is known. |
| `root_system_types` | Public API view for root system types lookup table |
| `roots` | Public API view for root system classification/geometry |
| `sampling_designs` | Sampling designs (inventory protocols). Readable by everyone; contributors write. |
| `scenarios` | Public API view: location-scoped scenarios (Location -> Scenario -> Variant), each a (management regime, climate pathway) pair with scenario_code = regime*10 + pathway. Insertable; omit the axis ids and they are derived from a conforming scenario_name. For names alongside ids use ue_scenarios. |
| `sensor_readings` | Public API view for sensor readings table |
| `sensor_tree_links` | Public API view for sensor-tree link table |
| `sensor_types` | Public API view for sensor types reference table |
| `sensors` | Public API view for sensors table |
| `shoot_elongation_types` | Public API view for shoot elongation types lookup table |
| `simulation_runs` | One row per growth simulation run: identity, configuration and the size of the trajectory it produced. Backed by trees.simulation_runs; counts aggregated from trees.growth_simulations. |
| `site_checklists` | Public API view: taxa recorded at or near each site, per source and radius (biodiversity.site_checklists). |
| `species` | Public API view for tree species reference table |
| `stand_summaries` | Per-hectare stand values of every variant for each sampling design of its site, all species (by_species false) and per species: estimate, standard error, relative standard error %, margin of error and sampling error % at 95 %, confidence interval, units, area and total. Census designs have no sampling error. Filter on variant_id; other confidence levels via /rpc/estimate_stand. |
| `stems` | Public API view for tree stems table |
| `strata` | Strata of stratified sampling designs, with area. |
| `teams` | Teams that own datasets. Readable by everyone; curators create and change them. |
| `tree_change_conflicts` |  |
| `tree_changes` |  |
| `tree_expansion_factors` | Trees per hectare each tree stands for (shared.expansion_factor_ha on the main stem's DBH), with the plot's design, stratum and sampling weight. Filter on variant_id. NULL where the plot has no area or design. |
| `tree_graph_edges` | Public API view for QSM topology edge overrides (observed/synthetic/derived) |
| `tree_microhabitats` | Public API view: tree-related microhabitats per tree with type, form, group, source code and provenance. Filter provenance <> 'predicted' for anything that counts biodiversity. |
| `tree_part_types` | Public API view for tree part types (CityGML feature classes) lookup table |
| `tree_surveys` |  |
| `trees` | Public API view for trees table |
| `ue_climate` | environments.environments merged across variant_name: one row per location, scenario, variant type and period, with each measurement column taken from whichever dataset supplied it. This is the read a scene makes -- ue_environments returns one row per dataset, which since XRFF-395 means two half-empty rows per window where a scenario picker wants one full one. `variant_names` and `process_names` carry the provenance the merge folds away; `conflicting_columns` is empty unless two datasets supplied the same measurement for the same window, in which case the value shown is an arbitrary one of them. Despite the name it also returns the scenario-less rows -- soil chemistry (both years NULL) and the measured soil aggregate -- because the grouping is by period, not by topic. GET /rest/v1/ue_climate?location_id=eq.1&scenario_name=eq.ssp370&order=start_year |
| `ue_environments` | environments.environments with its location, scenario, variant type and process joined to text, for Unreal. Every column is a scalar and the period is exposed as integer years as well as timestamps. A NULL scenario_name means the row is not a projection (an observed climatology or a permanent site property), not that a pathway is missing -- variant_name says which dataset it is. GET /rest/v1/ue_environments?location_id=eq.1&scenario_name=eq.ssp370&order=start_year |
| `ue_scenarios` | Scenario picker for Unreal: every scenario with its numeric code and text axes, how many tree-holding variants it has and the years they span, and baseline_variant_id -- the measured state (in natural_growth) its chain was projected from, so a picker can offer the base year in every scenario. has_trees=false rows are climate-data buckets. GET /rest/v1/ue_scenarios?location_id=eq.1&has_trees=eq.true&order=scenario_code |
| `ue_sensor_readings` | Enriched sensor time-series for UE Blueprint. Includes sensor type, unit, timestamp_unix (epoch seconds) and the sensor's location_id, keyed by sensor_id. Look up the linked tree once via ue_sensors, not per reading. GET /ue_sensor_readings?location_id=eq.<site>&order=timestamp.desc&limit=100000 (one site), or ?sensor_id=eq.<id>&order=timestamp.desc&limit=96 (one sensor). |
| `ue_sensors` | Flat sensor catalogue for UE Blueprint. One row per sensor with type, model (enriched instrument), data owner, location, latest reading (ISO and latest_timestamp_unix epoch seconds), linked tree info (populated after sensor_tree_links is filled), and the probe placement parsed from the label (placement_ring stem\|middle\|edge, placement_direction N\|E\|S\|W\|NE, placement_depth_cm, placement_distance_cm; NULL = the label carries none). GET /ue_sensors?tree_entity_id=eq.<tree_entity_id> |
| `ue_stand_summary` | public.stand_summaries under the ue_ prefix for Unreal: GET /ue_stand_summary?variant_id=eq.<id>&by_species=is.false |
| `ue_trees` | Flat tree catalogue for UE Blueprint import. One row per tree with the location/scenario/variant hierarchy (id + name at each level), the scenario axes (scenario_code = regime*10 + pathway, management_regime, climate_pathway), the variant's simulation_year / sort_order / time_delta_yrs, species, main-stem DBH, competition flag, tree_status (healthy \| dead = standing snag, render it \| harvested = gone, hide it), sensor cross-reference and projected source coordinates (original_x/original_y in source_crs, EPSG:32632 -- preferred for UE placement) plus flattened latitude/longitude. Filter by variant_id to load one time step. Pickers: ue_scenarios, ue_variants. |
| `ue_variants` | Time-step picker for Unreal: one row per variant with simulation_year (the number), variant_name (the text), sort_order, lineage and the scenario axes. GET /rest/v1/ue_variants?location_id=eq.1&scenario_code=eq.23&order=sort_order then GET /rest/v1/ue_trees?variant_id=eq.<id> |
| `variant_types` | Public API view for data variant type classifications |
| `variants` | Forest-state variants with location/scenario/type names, parent_variant_id lineage and the scenario axes (scenario_code, management_regime_name, climate_pathway_name) joined. Filter by location_id+scenario_id and order by sort_order for a site+scenario timeline. |
| `workflows` | The workflows that can be requested with request_job(), one row each, with the JSON Schema of the parameters each accepts. A row here is a name and a contract only -- what it executes is defined solely in the runner private config on the host that runs it. |
