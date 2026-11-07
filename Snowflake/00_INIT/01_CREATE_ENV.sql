-- =============================================================================
-- 01_CREATE_ENV
-- =============================================================================
-- Purpose:    Initialize Database, Schemas, and RBAC for London Lions FC
-- Author:     London Lions Analytics
-- UK English: Standardised
-- =============================================================================

-- Least privilege: USERADMIN creates roles, SYSADMIN creates and owns the database and warehouse.
-- ACCOUNTADMIN is not needed. Run this script as a user who holds both USERADMIN and SYSADMIN.
USE ROLE USERADMIN;
CREATE ROLE IF NOT EXISTS LIONS_ADMIN;
GRANT ROLE LIONS_ADMIN TO ROLE SYSADMIN;

USE ROLE SYSADMIN;

-- Database Setup
CREATE DATABASE IF NOT EXISTS LIONS_DB
COMMENT = 'Enterprise Data Platform for London Lions Football Club';

-- Schema Setup (Medallion Architecture)
CREATE SCHEMA IF NOT EXISTS LIONS_DB.STAGING COMMENT = 'Raw Landing Area (Transfermarkt)';
CREATE SCHEMA IF NOT EXISTS LIONS_DB.ODS COMMENT = 'Operational Data Store (Deduplicated)';
CREATE SCHEMA IF NOT EXISTS LIONS_DB.DOMAIN COMMENT = 'Analytical Domain (SPV Metrics)';
CREATE SCHEMA IF NOT EXISTS LIONS_DB.UTILS COMMENT = 'Operational Utilities & Logging';
CREATE SCHEMA IF NOT EXISTS LIONS_DB.GOVERNANCE COMMENT = 'Security & Compliance (Masking/RLS)';

-- Virtual Warehouse
CREATE WAREHOUSE IF NOT EXISTS LIONS_WH
WITH WAREHOUSE_SIZE = 'XSMALL'
AUTO_SUSPEND = 60
AUTO_RESUME = TRUE
INITIALLY_SUSPENDED = TRUE
COMMENT = 'Computational engine for LIONS_DB';

-- RBAC Foundation (the role was created above; SYSADMIN owns the objects, so it grants on them)
GRANT ALL PRIVILEGES ON DATABASE LIONS_DB TO ROLE LIONS_ADMIN;
GRANT ALL PRIVILEGES ON ALL SCHEMAS IN DATABASE LIONS_DB TO ROLE LIONS_ADMIN;
GRANT ALL PRIVILEGES ON WAREHOUSE LIONS_WH TO ROLE LIONS_ADMIN;

USE ROLE LIONS_ADMIN;
USE WAREHOUSE LIONS_WH;
USE DATABASE LIONS_DB;
