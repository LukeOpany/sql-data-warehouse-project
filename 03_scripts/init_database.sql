-- Create only missing objects. Existing data and connections are preserved.
USE master;
GO

IF DB_ID(N'DataWarehouse') IS NULL
    EXEC(N'CREATE DATABASE [DataWarehouse]');
GO

USE [DataWarehouse];
GO

-- A client may continue to this batch even if USE failed.
IF DB_NAME() <> N'DataWarehouse'
    THROW 50001, 'Select DataWarehouse before creating schemas.', 1;

IF SCHEMA_ID(N'bronze') IS NULL
    EXEC(N'CREATE SCHEMA [bronze] AUTHORIZATION [dbo]');

IF SCHEMA_ID(N'silver') IS NULL
    EXEC(N'CREATE SCHEMA [silver] AUTHORIZATION [dbo]');

IF SCHEMA_ID(N'gold') IS NULL
    EXEC(N'CREATE SCHEMA [gold] AUTHORIZATION [dbo]');

SELECT DB_NAME() AS database_name, name AS schema_name
FROM sys.schemas
WHERE name IN (N'bronze', N'silver', N'gold')
ORDER BY name;
GO
