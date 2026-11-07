-- =============================================================================
-- 03_INGESTION_INFRA
-- =============================================================================
-- Purpose:    Configure External Access for Kaggle API Ingestion
-- Note:       Snowflake documents that CREATE INTEGRATION "must be granted by the ACCOUNTADMIN role", so the
--             one grant below is the only statement that runs as ACCOUNTADMIN. LIONS_ADMIN then creates every
--             object. Needs USAGE on the secret and its schema (docs.snowflake.com, CREATE EXTERNAL ACCESS
--             INTEGRATION). Snowflake's pages disagree on whether a separate CREATE EXTERNAL ACCESS INTEGRATION
--             privilege is also required; only CREATE INTEGRATION is granted here. Not run against Snowflake.
-- =============================================================================

USE ROLE ACCOUNTADMIN;
GRANT CREATE INTEGRATION ON ACCOUNT TO ROLE LIONS_ADMIN;

USE ROLE LIONS_ADMIN;
USE DATABASE LIONS_DB;
USE SCHEMA STAGING;

-- 1. Create Network Rule for Kaggle API
-- A network rule holds no data, so CREATE OR REPLACE only recreates the definition.
CREATE OR REPLACE NETWORK RULE KAGGLE_API_NETWORK_RULE  -- noqa: PRS
  MODE = EGRESS
  TYPE = HOST_PORT
  VALUE_LIST = ('www.kaggle.com', 'api.kaggle.com', 'storage.googleapis.com')
  COMMENT = 'Allow outbound traffic to Kaggle API and GCS storage';

-- 2. Create Secret for Kaggle Credentials (Placeholder)
-- Usage: populate this as per the README instructions. IF NOT EXISTS so a re-run never overwrites credentials.
CREATE SECRET IF NOT EXISTS KAGGLE_API_CREDENTIALS
  TYPE = GENERIC_STRING
  SECRET_STRING = '{"username":"PLACEHOLDER","key":"PLACEHOLDER"}'
  COMMENT = 'Kaggle API username and key for player data ingestion';

-- 3. Create External Access Integration
-- An integration holds no data, so CREATE OR REPLACE is safe here (it only drops and recreates the definition).
CREATE OR REPLACE EXTERNAL ACCESS INTEGRATION KAGGLE_EXTERNAL_ACCESS_INT  -- noqa: PRS
  ALLOWED_NETWORK_RULES = (KAGGLE_API_NETWORK_RULE)
  ALLOWED_AUTHENTICATION_SECRETS = (KAGGLE_API_CREDENTIALS)
  ENABLED = TRUE
  COMMENT = 'Integration for Python SP to download Transfermarkt data';

-- 4. Grants so LIONS_ADMIN can use what it created (the documentation does not say that ownership implies USAGE or
--    READ on a secret, so they are granted explicitly)
GRANT USAGE ON SECRET KAGGLE_API_CREDENTIALS TO ROLE LIONS_ADMIN;
GRANT READ ON SECRET KAGGLE_API_CREDENTIALS TO ROLE LIONS_ADMIN;
GRANT USAGE ON INTEGRATION KAGGLE_EXTERNAL_ACCESS_INT TO ROLE LIONS_ADMIN;
