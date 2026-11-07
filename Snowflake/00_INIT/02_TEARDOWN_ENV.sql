-- =============================================================================
-- 02_TEARDOWN_ENV
-- =============================================================================
-- Purpose:    Decommission LIONS_DB and associated objects
-- Author:     London Lions Analytics
-- =============================================================================

-- sql-quality: allow-drop (this script exists to remove the environment)

-- Least privilege: SYSADMIN owns the database and warehouse, USERADMIN owns the role. ACCOUNTADMIN is not needed.
USE ROLE SYSADMIN;
DROP DATABASE IF EXISTS LIONS_DB;
DROP WAREHOUSE IF EXISTS LIONS_WH;

USE ROLE USERADMIN;
DROP ROLE IF EXISTS LIONS_ADMIN;

-- Note: Drops cascade to all schemas, tables, views, and procedures.
