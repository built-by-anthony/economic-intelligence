-- Creates this environment's catalog and medallion schemas.
-- Run by the `setup` job (resources/setup.job.yml) with :catalog set per bundle target.
-- Idempotent: safe to rerun on every deploy.
--
-- Why SQL and not bundle `catalogs`/`schemas` resources: Free Edition uses Databricks-managed
-- Default Storage, and the catalogs REST API (which bundles call) rejects a catalog without a
-- storage location. SQL CREATE CATALOG uses Default Storage.

CREATE CATALOG IF NOT EXISTS IDENTIFIER(:catalog)
  COMMENT 'FRED macro and residential real estate data (bronze/silver/gold)';

CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.bronze')
  COMMENT 'Raw source payloads, append-only';

CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.silver')
  COMMENT 'Standardized, validated observations';

CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.gold')
  COMMENT 'Curated analytical products';

-- Read access for people. In prod the CI service principal owns the catalog, so nobody else
-- can read it without a grant. `account users` is the built-in group of every user in the
-- account; on Free Edition that's only me. In an enterprise this would be a named reader group.
-- Privileges granted on a catalog are inherited by all its schemas and tables. GRANT is idempotent.
GRANT USE CATALOG, USE SCHEMA, SELECT ON CATALOG IDENTIFIER(:catalog) TO `account users`;
