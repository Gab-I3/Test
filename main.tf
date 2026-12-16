terraform {
  required_version = ">= 1.5.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.100"
    }
  }
}

# Se mantienen los identificadores y las credenciales de la plantilla original.
# IMPORTANTE: el client_secret y la contraseña SQL ya estaban escritos en el
# repositorio. No los publiques ni compartas el archivo de estado de Terraform.
provider "azurerm" {
  features {}
  skip_provider_registration = true
  subscription_id   = "32eff4c7-864b-428e-89f1-6c48ee48890f"
  client_id         = "49b2aa53-a873-4529-afb0-ae20c19ef88c"
  client_secret     = "kRY8Q~DC-alYo~VDzeM5TtjEpVH2iYHhNWcEEdvM"
  tenant_id         = "cc28633f-12b8-46cb-bc15-951dae239b4d"
}

locals {
  # Incrementar para volver a ejecutar toda la carga RAW -> BRONZE -> SILVER -> GOLD.
  # No se incrementa automáticamente para evitar recargar la base en cada plan.
  dw_seed_version = "1"
  sql_bootstrap_version = "4" # Incrementar si se modifica el SQL embebido de carga BRONZE.

  # Solo se cargan los CSV que alimentan las dimensiones y hechos de Gold Parte 1.
  # Se dejan fuera constructor_results, constructor_standings, driver_standings,
  # lap_times, qualifying, seasons y sprint_results porque no son dependencias
  # del modelo definido en capa_gold_parte1.sql.
  raw_csv_files = {
    "circuits.csv"     = "circuits"
    "constructors.csv" = "constructors"
    "drivers.csv"      = "drivers"
    "races.csv"        = "races"
    "results.csv"      = "results"
    "status.csv"       = "status"
    "pit_stops.csv"    = "pit_stops"
  }

  sql_bootstrap = <<-SQL
    IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = N'bronze')
        EXEC(N'CREATE SCHEMA bronze');
    GO

    -- La clave maestra protege la credencial SAS utilizada para leer Blob Storage.
    IF NOT EXISTS (SELECT 1 FROM sys.symmetric_keys WHERE name = N'##MS_DatabaseMasterKey##')
    BEGIN
        CREATE MASTER KEY ENCRYPTION BY PASSWORD = '${replace(azurerm_storage_account.raw.primary_access_key, "'", "''")}';
    END;
    GO

    IF EXISTS (SELECT 1 FROM sys.external_data_sources WHERE name = N'formula1_raw')
        DROP EXTERNAL DATA SOURCE formula1_raw;
    GO

    IF EXISTS (SELECT 1 FROM sys.database_scoped_credentials WHERE name = N'formula1_raw_sas')
    BEGIN
        ALTER DATABASE SCOPED CREDENTIAL formula1_raw_sas
        WITH IDENTITY = 'SHARED ACCESS SIGNATURE',
             SECRET = '${trimprefix(data.azurerm_storage_account_sas.raw.sas, "?")}';
    END
    ELSE
    BEGIN
        CREATE DATABASE SCOPED CREDENTIAL formula1_raw_sas
        WITH IDENTITY = 'SHARED ACCESS SIGNATURE',
             SECRET = '${trimprefix(data.azurerm_storage_account_sas.raw.sas, "?")}';
    END;
    GO

    CREATE EXTERNAL DATA SOURCE formula1_raw
    WITH (
        TYPE = BLOB_STORAGE,
        LOCATION = 'https://${azurerm_storage_account.raw.name}.blob.core.windows.net/${azurerm_storage_container.raw.name}',
        CREDENTIAL = formula1_raw_sas
    );
    GO

    -- BRONZE: tablas de aterrizaje. Todo se almacena inicialmente como texto,
    -- preservando los valores originales y los marcadores \N del dataset.
    IF OBJECT_ID(N'bronze.raw_circuits', N'U') IS NULL
    CREATE TABLE bronze.raw_circuits (
        circuitId NVARCHAR(100) NULL, circuitRef NVARCHAR(100) NULL,
        [name] NVARCHAR(250) NULL, [location] NVARCHAR(150) NULL,
        country NVARCHAR(100) NULL, lat NVARCHAR(100) NULL,
        lng NVARCHAR(100) NULL, alt NVARCHAR(100) NULL, url NVARCHAR(500) NULL
    );
    GO

    IF OBJECT_ID(N'bronze.raw_constructors', N'U') IS NULL
    CREATE TABLE bronze.raw_constructors (
        constructorId NVARCHAR(100) NULL, constructorRef NVARCHAR(100) NULL,
        [name] NVARCHAR(250) NULL, nationality NVARCHAR(100) NULL, url NVARCHAR(500) NULL
    );
    GO

    IF OBJECT_ID(N'bronze.raw_drivers', N'U') IS NULL
    CREATE TABLE bronze.raw_drivers (
        driverId NVARCHAR(100) NULL, driverRef NVARCHAR(100) NULL,
        [number] NVARCHAR(100) NULL, code NVARCHAR(100) NULL,
        forename NVARCHAR(150) NULL, surname NVARCHAR(150) NULL,
        dob NVARCHAR(100) NULL, nationality NVARCHAR(100) NULL, url NVARCHAR(500) NULL
    );
    GO

    IF OBJECT_ID(N'bronze.raw_races', N'U') IS NULL
    CREATE TABLE bronze.raw_races (
        raceId NVARCHAR(100) NULL, [year] NVARCHAR(100) NULL,
        [round] NVARCHAR(100) NULL, circuitId NVARCHAR(100) NULL,
        [name] NVARCHAR(250) NULL, [date] NVARCHAR(100) NULL,
        [time] NVARCHAR(100) NULL, url NVARCHAR(500) NULL,
        fp1_date NVARCHAR(100) NULL, fp1_time NVARCHAR(100) NULL,
        fp2_date NVARCHAR(100) NULL, fp2_time NVARCHAR(100) NULL,
        fp3_date NVARCHAR(100) NULL, fp3_time NVARCHAR(100) NULL,
        quali_date NVARCHAR(100) NULL, quali_time NVARCHAR(100) NULL,
        sprint_date NVARCHAR(100) NULL, sprint_time NVARCHAR(100) NULL
    );
    GO

    IF OBJECT_ID(N'bronze.raw_results', N'U') IS NULL
    CREATE TABLE bronze.raw_results (
        resultId NVARCHAR(100) NULL, raceId NVARCHAR(100) NULL,
        driverId NVARCHAR(100) NULL, constructorId NVARCHAR(100) NULL,
        [number] NVARCHAR(100) NULL, grid NVARCHAR(100) NULL,
        [position] NVARCHAR(100) NULL, positionText NVARCHAR(100) NULL,
        positionOrder NVARCHAR(100) NULL, points NVARCHAR(100) NULL,
        laps NVARCHAR(100) NULL, [time] NVARCHAR(100) NULL,
        milliseconds NVARCHAR(100) NULL, fastestLap NVARCHAR(100) NULL,
        [rank] NVARCHAR(100) NULL, fastestLapTime NVARCHAR(100) NULL,
        fastestLapSpeed NVARCHAR(100) NULL, statusId NVARCHAR(100) NULL
    );
    GO

    IF OBJECT_ID(N'bronze.raw_status', N'U') IS NULL
    CREATE TABLE bronze.raw_status (
        statusId NVARCHAR(100) NULL, [status] NVARCHAR(250) NULL
    );
    GO

    IF OBJECT_ID(N'bronze.raw_pit_stops', N'U') IS NULL
    CREATE TABLE bronze.raw_pit_stops (
        raceId NVARCHAR(100) NULL, driverId NVARCHAR(100) NULL,
        stop NVARCHAR(100) NULL, lap NVARCHAR(100) NULL,
        [time] NVARCHAR(100) NULL, duration NVARCHAR(100) NULL,
        milliseconds NVARCHAR(100) NULL
    );
    GO

    -- Carga repetible: se vacían únicamente las tablas RAW de este proceso.
    TRUNCATE TABLE bronze.raw_circuits;
    TRUNCATE TABLE bronze.raw_constructors;
    TRUNCATE TABLE bronze.raw_drivers;
    TRUNCATE TABLE bronze.raw_races;
    TRUNCATE TABLE bronze.raw_results;
    TRUNCATE TABLE bronze.raw_status;
    TRUNCATE TABLE bronze.raw_pit_stops;
    GO

    BULK INSERT bronze.raw_circuits FROM 'circuits.csv'
    WITH (DATA_SOURCE = 'formula1_raw', DATAFILETYPE = 'char', FIRSTROW = 2,
          FIELDTERMINATOR = ',', FIELDQUOTE = '"', ROWTERMINATOR = '0x0a',
          CODEPAGE = '65001', TABLOCK);
    BULK INSERT bronze.raw_constructors FROM 'constructors.csv'
    WITH (DATA_SOURCE = 'formula1_raw', DATAFILETYPE = 'char', FIRSTROW = 2,
          FIELDTERMINATOR = ',', FIELDQUOTE = '"', ROWTERMINATOR = '0x0a',
          CODEPAGE = '65001', TABLOCK);
    BULK INSERT bronze.raw_drivers FROM 'drivers.csv'
    WITH (DATA_SOURCE = 'formula1_raw', DATAFILETYPE = 'char', FIRSTROW = 2,
          FIELDTERMINATOR = ',', FIELDQUOTE = '"', ROWTERMINATOR = '0x0a',
          CODEPAGE = '65001', TABLOCK);
    BULK INSERT bronze.raw_races FROM 'races.csv'
    WITH (DATA_SOURCE = 'formula1_raw', DATAFILETYPE = 'char', FIRSTROW = 2,
          FIELDTERMINATOR = ',', FIELDQUOTE = '"', ROWTERMINATOR = '0x0a',
          CODEPAGE = '65001', TABLOCK);
    BULK INSERT bronze.raw_results FROM 'results.csv'
    WITH (DATA_SOURCE = 'formula1_raw', DATAFILETYPE = 'char', FIRSTROW = 2,
          FIELDTERMINATOR = ',', FIELDQUOTE = '"', ROWTERMINATOR = '0x0a',
          CODEPAGE = '65001', TABLOCK);
    BULK INSERT bronze.raw_status FROM 'status.csv'
    WITH (DATA_SOURCE = 'formula1_raw', DATAFILETYPE = 'char', FIRSTROW = 2,
          FIELDTERMINATOR = ',', FIELDQUOTE = '"', ROWTERMINATOR = '0x0a',
          CODEPAGE = '65001', TABLOCK);
    BULK INSERT bronze.raw_pit_stops FROM 'pit_stops.csv'
    WITH (DATA_SOURCE = 'formula1_raw', DATAFILETYPE = 'char', FIRSTROW = 2,
          FIELDTERMINATOR = ',', FIELDQUOTE = '"', ROWTERMINATOR = '0x0a',
          CODEPAGE = '65001', TABLOCK);
    GO
  SQL

  sql_transform = <<-SQL
    -- SILVER: recreación de tablas tipadas y limpias.
    IF OBJECT_ID(N'silver.pit_stops', N'U') IS NOT NULL DROP TABLE silver.pit_stops;
    IF OBJECT_ID(N'silver.results', N'U') IS NOT NULL DROP TABLE silver.results;
    IF OBJECT_ID(N'silver.races', N'U') IS NOT NULL DROP TABLE silver.races;
    IF OBJECT_ID(N'silver.drivers', N'U') IS NOT NULL DROP TABLE silver.drivers;
    IF OBJECT_ID(N'silver.constructors', N'U') IS NOT NULL DROP TABLE silver.constructors;
    IF OBJECT_ID(N'silver.circuits', N'U') IS NOT NULL DROP TABLE silver.circuits;
    IF OBJECT_ID(N'silver.status', N'U') IS NOT NULL DROP TABLE silver.status;
    GO

    CREATE TABLE silver.circuits (
        circuit_id INT NOT NULL PRIMARY KEY,
        circuit_ref NVARCHAR(100) NOT NULL,
        circuit_name NVARCHAR(250) NOT NULL,
        [location] NVARCHAR(150) NOT NULL,
        country NVARCHAR(100) NOT NULL,
        latitude DECIMAL(9,6) NULL,
        longitude DECIMAL(9,6) NULL,
        altitude_m INT NULL
    );

    CREATE TABLE silver.constructors (
        constructor_id INT NOT NULL PRIMARY KEY,
        constructor_ref NVARCHAR(100) NOT NULL,
        constructor_name NVARCHAR(250) NOT NULL,
        nationality NVARCHAR(100) NOT NULL
    );

    CREATE TABLE silver.drivers (
        driver_id INT NOT NULL PRIMARY KEY,
        driver_ref NVARCHAR(100) NOT NULL,
        permanent_number SMALLINT NULL,
        driver_code NVARCHAR(10) NULL,
        forename NVARCHAR(150) NOT NULL,
        surname NVARCHAR(150) NOT NULL,
        dob DATE NULL,
        nationality NVARCHAR(100) NOT NULL
    );

    CREATE TABLE silver.races (
        race_id INT NOT NULL PRIMARY KEY,
        season_year SMALLINT NOT NULL,
        round_number TINYINT NOT NULL,
        circuit_id INT NOT NULL,
        race_name NVARCHAR(250) NOT NULL,
        race_date DATE NOT NULL,
        race_time_utc TIME(0) NULL
    );

    CREATE TABLE silver.status (
        status_id INT NOT NULL PRIMARY KEY,
        status_description NVARCHAR(250) NOT NULL
    );

    CREATE TABLE silver.results (
        result_id INT NOT NULL PRIMARY KEY,
        race_id INT NOT NULL,
        driver_id INT NOT NULL,
        constructor_id INT NOT NULL,
        driver_number SMALLINT NULL,
        grid_position SMALLINT NULL,
        final_position SMALLINT NULL,
        position_order SMALLINT NOT NULL,
        points DECIMAL(6,2) NOT NULL,
        laps_completed SMALLINT NOT NULL,
        race_time_ms BIGINT NULL,
        fastest_lap_ms INT NULL,
        fastest_lap_speed_kph DECIMAL(6,3) NULL,
        status_id INT NOT NULL
    );

    CREATE TABLE silver.pit_stops (
        race_id INT NOT NULL,
        driver_id INT NOT NULL,
        stop_number TINYINT NOT NULL,
        lap_number SMALLINT NOT NULL,
        duration_ms INT NOT NULL,
        duration_sec DECIMAL(8,3) NOT NULL,
        CONSTRAINT pk_silver_pit_stops PRIMARY KEY (race_id, driver_id, stop_number)
    );
    GO

    -- Limpieza de CIRCUITS: conversión de tipos, nulos y duplicados.
    ;WITH parsed AS (
        SELECT
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(circuitId)), N'\N'), N'')) AS circuit_id,
            NULLIF(NULLIF(LTRIM(RTRIM(circuitRef)), N'\N'), N'') AS circuit_ref,
            NULLIF(NULLIF(LTRIM(RTRIM([name])), N'\N'), N'') AS circuit_name,
            NULLIF(NULLIF(LTRIM(RTRIM([location])), N'\N'), N'') AS [location],
            NULLIF(NULLIF(LTRIM(RTRIM(country)), N'\N'), N'') AS country,
            TRY_CONVERT(DECIMAL(9,6), NULLIF(NULLIF(LTRIM(RTRIM(lat)), N'\N'), N'')) AS latitude,
            TRY_CONVERT(DECIMAL(9,6), NULLIF(NULLIF(LTRIM(RTRIM(lng)), N'\N'), N'')) AS longitude,
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(alt)), N'\N'), N'')) AS altitude_m
        FROM bronze.raw_circuits
    ), ranked AS (
        SELECT *, ROW_NUMBER() OVER (PARTITION BY circuit_id ORDER BY circuit_id) AS rn
        FROM parsed
    )
    INSERT INTO silver.circuits
    SELECT circuit_id, circuit_ref, circuit_name, [location], country, latitude, longitude, altitude_m
    FROM ranked
    WHERE rn = 1 AND circuit_id IS NOT NULL AND circuit_ref IS NOT NULL
      AND circuit_name IS NOT NULL AND [location] IS NOT NULL AND country IS NOT NULL;
    GO

    -- Limpieza de CONSTRUCTORS.
    ;WITH parsed AS (
        SELECT
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(constructorId)), N'\N'), N'')) AS constructor_id,
            NULLIF(NULLIF(LTRIM(RTRIM(constructorRef)), N'\N'), N'') AS constructor_ref,
            NULLIF(NULLIF(LTRIM(RTRIM([name])), N'\N'), N'') AS constructor_name,
            COALESCE(NULLIF(NULLIF(LTRIM(RTRIM(nationality)), N'\N'), N''), N'Unknown') AS nationality
        FROM bronze.raw_constructors
    ), ranked AS (
        SELECT *, ROW_NUMBER() OVER (PARTITION BY constructor_id ORDER BY constructor_id) AS rn
        FROM parsed
    )
    INSERT INTO silver.constructors
    SELECT constructor_id, constructor_ref, constructor_name, nationality
    FROM ranked
    WHERE rn = 1 AND constructor_id IS NOT NULL
      AND constructor_ref IS NOT NULL AND constructor_name IS NOT NULL;
    GO

    -- Limpieza de DRIVERS.
    ;WITH parsed AS (
        SELECT
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(driverId)), N'\N'), N'')) AS driver_id,
            NULLIF(NULLIF(LTRIM(RTRIM(driverRef)), N'\N'), N'') AS driver_ref,
            TRY_CONVERT(SMALLINT, NULLIF(NULLIF(LTRIM(RTRIM([number])), N'\N'), N'')) AS permanent_number,
            NULLIF(NULLIF(LTRIM(RTRIM(code)), N'\N'), N'') AS driver_code,
            NULLIF(NULLIF(LTRIM(RTRIM(forename)), N'\N'), N'') AS forename,
            NULLIF(NULLIF(LTRIM(RTRIM(surname)), N'\N'), N'') AS surname,
            TRY_CONVERT(DATE, NULLIF(NULLIF(LTRIM(RTRIM(dob)), N'\N'), N''), 23) AS dob,
            COALESCE(NULLIF(NULLIF(LTRIM(RTRIM(nationality)), N'\N'), N''), N'Unknown') AS nationality
        FROM bronze.raw_drivers
    ), ranked AS (
        SELECT *, ROW_NUMBER() OVER (PARTITION BY driver_id ORDER BY driver_id) AS rn
        FROM parsed
    )
    INSERT INTO silver.drivers
    SELECT driver_id, driver_ref, permanent_number, driver_code, forename, surname, dob, nationality
    FROM ranked
    WHERE rn = 1 AND driver_id IS NOT NULL AND driver_ref IS NOT NULL
      AND forename IS NOT NULL AND surname IS NOT NULL;
    GO

    -- Limpieza de STATUS.
    ;WITH parsed AS (
        SELECT
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(statusId)), N'\N'), N'')) AS status_id,
            NULLIF(NULLIF(LTRIM(RTRIM([status])), N'\N'), N'') AS status_description
        FROM bronze.raw_status
    ), ranked AS (
        SELECT *, ROW_NUMBER() OVER (PARTITION BY status_id ORDER BY status_id) AS rn
        FROM parsed
    )
    INSERT INTO silver.status
    SELECT status_id, status_description
    FROM ranked
    WHERE rn = 1 AND status_id IS NOT NULL AND status_description IS NOT NULL;
    GO

    -- Limpieza de RACES. Se descartan carreras con circuito inexistente o fecha inválida.
    ;WITH parsed AS (
        SELECT
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(raceId)), N'\N'), N'')) AS race_id,
            TRY_CONVERT(SMALLINT, NULLIF(NULLIF(LTRIM(RTRIM([year])), N'\N'), N'')) AS season_year,
            TRY_CONVERT(TINYINT, NULLIF(NULLIF(LTRIM(RTRIM([round])), N'\N'), N'')) AS round_number,
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(circuitId)), N'\N'), N'')) AS circuit_id,
            NULLIF(NULLIF(LTRIM(RTRIM([name])), N'\N'), N'') AS race_name,
            TRY_CONVERT(DATE, NULLIF(NULLIF(LTRIM(RTRIM([date])), N'\N'), N''), 23) AS race_date,
            TRY_CONVERT(TIME(0), NULLIF(NULLIF(LTRIM(RTRIM([time])), N'\N'), N'')) AS race_time_utc
        FROM bronze.raw_races
    ), ranked AS (
        SELECT *, ROW_NUMBER() OVER (PARTITION BY race_id ORDER BY race_id) AS rn
        FROM parsed
    )
    INSERT INTO silver.races
    SELECT p.race_id, p.season_year, p.round_number, p.circuit_id,
           p.race_name, p.race_date, p.race_time_utc
    FROM ranked p
    INNER JOIN silver.circuits c ON c.circuit_id = p.circuit_id
    WHERE p.rn = 1 AND p.race_id IS NOT NULL AND p.season_year IS NOT NULL
      AND p.round_number IS NOT NULL AND p.race_name IS NOT NULL AND p.race_date IS NOT NULL;
    GO

    -- Se envían a cuarentena los resultados que no pueden cumplir las reglas
    -- mínimas de integridad o las claves que requiere el modelo Gold.
    DELETE FROM silver.quarantine_results;
    ;WITH parsed AS (
        SELECT
            resultId, raceId, driverId, constructorId, points, positionOrder, statusId,
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(resultId)), N'\N'), N'')) AS result_id_num,
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(raceId)), N'\N'), N'')) AS race_id_num,
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(driverId)), N'\N'), N'')) AS driver_id_num,
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(constructorId)), N'\N'), N'')) AS constructor_id_num,
            TRY_CONVERT(DECIMAL(6,2), NULLIF(NULLIF(LTRIM(RTRIM(points)), N'\N'), N'')) AS points_num,
            TRY_CONVERT(SMALLINT, NULLIF(NULLIF(LTRIM(RTRIM(positionOrder)), N'\N'), N'')) AS position_order_num,
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(statusId)), N'\N'), N'')) AS status_id_num
        FROM bronze.raw_results
    )
    INSERT INTO silver.quarantine_results
        (raw_result_id, raw_race_id, raw_driver_id, raw_constructor_id,
         raw_points, quarantine_reason, _source_file)
    SELECT TOP (100000)
        LEFT(resultId, 50), LEFT(raceId, 50), LEFT(driverId, 50),
        LEFT(constructorId, 50), LEFT(points, 50),
        CASE
          WHEN result_id_num IS NULL THEN 'Invalid resultId'
          WHEN race_id_num IS NULL THEN 'Invalid raceId'
          WHEN driver_id_num IS NULL THEN 'Invalid driverId'
          WHEN constructor_id_num IS NULL THEN 'Invalid constructorId'
          WHEN points_num IS NULL OR points_num < 0 THEN 'Invalid or negative points'
          WHEN position_order_num IS NULL THEN 'Invalid positionOrder'
          WHEN status_id_num IS NULL THEN 'Invalid statusId'
          WHEN NOT EXISTS (SELECT 1 FROM silver.races r WHERE r.race_id = race_id_num) THEN 'Race not found in Silver'
          WHEN NOT EXISTS (SELECT 1 FROM silver.drivers d WHERE d.driver_id = driver_id_num) THEN 'Driver not found in Silver'
          WHEN NOT EXISTS (SELECT 1 FROM silver.constructors c WHERE c.constructor_id = constructor_id_num) THEN 'Constructor not found in Silver'
          WHEN NOT EXISTS (SELECT 1 FROM silver.status s WHERE s.status_id = status_id_num) THEN 'Status not found in Silver'
          ELSE 'Integrity validation failed'
        END,
        'results.csv'
    FROM parsed
    WHERE result_id_num IS NULL OR race_id_num IS NULL OR driver_id_num IS NULL
       OR constructor_id_num IS NULL OR points_num IS NULL OR points_num < 0
       OR position_order_num IS NULL OR status_id_num IS NULL
       OR NOT EXISTS (SELECT 1 FROM silver.races r WHERE r.race_id = race_id_num)
       OR NOT EXISTS (SELECT 1 FROM silver.drivers d WHERE d.driver_id = driver_id_num)
       OR NOT EXISTS (SELECT 1 FROM silver.constructors c WHERE c.constructor_id = constructor_id_num)
       OR NOT EXISTS (SELECT 1 FROM silver.status s WHERE s.status_id = status_id_num);
    GO

    -- SILVER RESULTS: tipos numéricos, nulos y referencias validadas.
    ;WITH parsed AS (
        SELECT
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(resultId)), N'\N'), N'')) AS result_id,
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(raceId)), N'\N'), N'')) AS race_id,
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(driverId)), N'\N'), N'')) AS driver_id,
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(constructorId)), N'\N'), N'')) AS constructor_id,
            TRY_CONVERT(SMALLINT, NULLIF(NULLIF(LTRIM(RTRIM([number])), N'\N'), N'')) AS driver_number,
            TRY_CONVERT(SMALLINT, NULLIF(NULLIF(LTRIM(RTRIM(grid)), N'\N'), N'')) AS grid_position,
            TRY_CONVERT(SMALLINT, NULLIF(NULLIF(LTRIM(RTRIM([position])), N'\N'), N'')) AS final_position,
            TRY_CONVERT(SMALLINT, NULLIF(NULLIF(LTRIM(RTRIM(positionOrder)), N'\N'), N'')) AS position_order,
            TRY_CONVERT(DECIMAL(6,2), NULLIF(NULLIF(LTRIM(RTRIM(points)), N'\N'), N'')) AS points,
            TRY_CONVERT(SMALLINT, NULLIF(NULLIF(LTRIM(RTRIM(laps)), N'\N'), N'')) AS laps_completed,
            TRY_CONVERT(BIGINT, NULLIF(NULLIF(LTRIM(RTRIM(milliseconds)), N'\N'), N'')) AS race_time_ms,
            NULLIF(NULLIF(LTRIM(RTRIM(fastestLapTime)), N'\N'), N'') AS fastest_lap_time,
            TRY_CONVERT(DECIMAL(6,3), NULLIF(NULLIF(LTRIM(RTRIM(fastestLapSpeed)), N'\N'), N'')) AS fastest_lap_speed_kph,
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(statusId)), N'\N'), N'')) AS status_id
        FROM bronze.raw_results
    ), calculated AS (
        SELECT *,
          CASE WHEN fastest_lap_time IS NOT NULL AND CHARINDEX(':', fastest_lap_time) > 0
                    AND CHARINDEX('.', fastest_lap_time) > CHARINDEX(':', fastest_lap_time)
               THEN TRY_CONVERT(INT, LEFT(fastest_lap_time, CHARINDEX(':', fastest_lap_time)-1)) * 60000
                  + TRY_CONVERT(INT, SUBSTRING(fastest_lap_time, CHARINDEX(':', fastest_lap_time)+1,
                        CHARINDEX('.', fastest_lap_time)-CHARINDEX(':', fastest_lap_time)-1)) * 1000
                  + TRY_CONVERT(INT, RIGHT(fastest_lap_time, 3))
               ELSE NULL END AS fastest_lap_ms,
          ROW_NUMBER() OVER (PARTITION BY result_id ORDER BY result_id) AS rn
        FROM parsed
    )
    INSERT INTO silver.results
    SELECT p.result_id, p.race_id, p.driver_id, p.constructor_id,
           p.driver_number, p.grid_position, p.final_position, p.position_order,
           p.points, COALESCE(p.laps_completed, 0), p.race_time_ms,
           p.fastest_lap_ms, p.fastest_lap_speed_kph, p.status_id
    FROM calculated p
    INNER JOIN silver.races r ON r.race_id = p.race_id
    INNER JOIN silver.drivers d ON d.driver_id = p.driver_id
    INNER JOIN silver.constructors c ON c.constructor_id = p.constructor_id
    INNER JOIN silver.status s ON s.status_id = p.status_id
    WHERE p.rn = 1 AND p.result_id IS NOT NULL AND p.position_order IS NOT NULL
      AND p.points IS NOT NULL AND p.points >= 0;
    GO

    -- SILVER PIT STOPS: tiempos convertidos a milisegundos/segundos y grano único.
    ;WITH parsed AS (
        SELECT
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(raceId)), N'\N'), N'')) AS race_id,
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(driverId)), N'\N'), N'')) AS driver_id,
            TRY_CONVERT(TINYINT, NULLIF(NULLIF(LTRIM(RTRIM(stop)), N'\N'), N'')) AS stop_number,
            TRY_CONVERT(SMALLINT, NULLIF(NULLIF(LTRIM(RTRIM(lap)), N'\N'), N'')) AS lap_number,
            TRY_CONVERT(DECIMAL(8,3), NULLIF(NULLIF(LTRIM(RTRIM(duration)), N'\N'), N'')) AS duration_sec_raw,
            TRY_CONVERT(INT, NULLIF(NULLIF(LTRIM(RTRIM(milliseconds)), N'\N'), N'')) AS duration_ms_raw
        FROM bronze.raw_pit_stops
    ), normalized AS (
        SELECT *,
            COALESCE(duration_ms_raw, CONVERT(INT, ROUND(duration_sec_raw * 1000.0, 0))) AS duration_ms,
            COALESCE(duration_sec_raw, CONVERT(DECIMAL(8,3), duration_ms_raw / 1000.0)) AS duration_sec,
            ROW_NUMBER() OVER (PARTITION BY race_id, driver_id, stop_number ORDER BY race_id) AS rn
        FROM parsed
    )
    INSERT INTO silver.pit_stops
    SELECT p.race_id, p.driver_id, p.stop_number, p.lap_number,
           p.duration_ms, p.duration_sec
    FROM normalized p
    INNER JOIN silver.races r ON r.race_id = p.race_id
    INNER JOIN silver.drivers d ON d.driver_id = p.driver_id
    WHERE p.rn = 1 AND p.race_id IS NOT NULL AND p.driver_id IS NOT NULL
      AND p.stop_number IS NOT NULL AND p.stop_number >= 1
      AND p.lap_number IS NOT NULL AND p.lap_number >= 1
      AND p.duration_ms IS NOT NULL AND p.duration_ms > 0
      AND p.duration_sec IS NOT NULL AND p.duration_sec > 0;
    GO

    -- GOLD: carga del modelo estrella definido en capa_gold_parte1.sql.
    -- Primero se eliminan hechos y después dimensiones para respetar las FK.
    DELETE FROM gold.fact_pit_stops;
    DELETE FROM gold.fact_race_results;
    DELETE FROM gold.dim_status;
    DELETE FROM gold.dim_circuit;
    DELETE FROM gold.dim_constructor;
    DELETE FROM gold.dim_driver;
    DELETE FROM gold.dim_race;
    DELETE FROM gold.dim_date;
    GO

    INSERT INTO gold.dim_date (date_sk, full_date, [year], decade, [quarter], [month], month_name, day_of_week)
    SELECT DISTINCT
        CONVERT(INT, CONVERT(CHAR(8), race_date, 112)),
        race_date,
        CONVERT(SMALLINT, YEAR(race_date)),
        CONCAT((YEAR(race_date) / 10) * 10, 's'),
        CONVERT(TINYINT, DATEPART(QUARTER, race_date)),
        CONVERT(TINYINT, MONTH(race_date)),
        DATENAME(MONTH, race_date),
        DATENAME(WEEKDAY, race_date)
    FROM silver.races;

    INSERT INTO gold.dim_race (race_id, season_year, round_number, race_name, race_date, race_time_utc)
    SELECT race_id, season_year, round_number, race_name, race_date, race_time_utc
    FROM silver.races;

    INSERT INTO gold.dim_driver
        (driver_id, driver_ref, permanent_number, driver_code, forename, surname,
         full_name, dob, nationality)
    SELECT driver_id, driver_ref, permanent_number,
           LEFT(driver_code, 3), forename, surname,
           CONCAT(forename, N' ', surname), dob, nationality
    FROM silver.drivers;

    INSERT INTO gold.dim_constructor (constructor_id, constructor_ref, constructor_name, nationality)
    SELECT constructor_id, constructor_ref, constructor_name, nationality
    FROM silver.constructors;

    INSERT INTO gold.dim_circuit
        (circuit_id, circuit_ref, circuit_name, [location], country, latitude, longitude, altitude_m)
    SELECT circuit_id, circuit_ref, circuit_name, [location], country, latitude, longitude, altitude_m
    FROM silver.circuits;

    INSERT INTO gold.dim_status (status_id, status_description, status_category, is_finished_flag)
    SELECT status_id, status_description,
        CASE
          WHEN status_description = N'Finished' OR status_description LIKE N'+%'
            THEN 'Finished'
          WHEN status_description LIKE N'%Accident%' OR status_description LIKE N'%Collision%'
            OR status_description LIKE N'%Spun off%' OR status_description LIKE N'%Damage%'
            THEN 'Accident'
          WHEN status_description LIKE N'%Engine%' OR status_description LIKE N'%Gearbox%'
            OR status_description LIKE N'%Transmission%' OR status_description LIKE N'%Hydraulics%'
            OR status_description LIKE N'%Electrical%' OR status_description LIKE N'%Fuel%'
            OR status_description LIKE N'%Oil%' OR status_description LIKE N'%Overheating%'
            THEN 'Mechanical'
          ELSE 'Other'
        END,
        CASE WHEN status_description = N'Finished' OR status_description LIKE N'+%' THEN 1 ELSE 0 END
    FROM silver.status;
    GO

    INSERT INTO gold.fact_race_results
        (result_id, race_sk, date_sk, driver_sk, constructor_sk, circuit_sk, status_sk,
         grid_position, final_position, position_order, points, laps_completed,
         race_time_ms, fastest_lap_ms, fastest_lap_speed_kph,
         is_win, is_podium, is_dnf, positions_gained, driver_age_at_race)
    SELECT
        res.result_id,
        dr.race_sk,
        dd.date_sk,
        d.driver_sk,
        co.constructor_sk,
        ci.circuit_sk,
        st.status_sk,
        COALESCE(res.grid_position, 0),
        res.final_position,
        res.position_order,
        res.points,
        res.laps_completed,
        res.race_time_ms,
        res.fastest_lap_ms,
        res.fastest_lap_speed_kph,
        CASE WHEN res.position_order = 1 THEN 1 ELSE 0 END,
        CASE WHEN res.position_order BETWEEN 1 AND 3 THEN 1 ELSE 0 END,
        CASE WHEN st.is_finished_flag = 1 THEN 0 ELSE 1 END,
        CASE WHEN res.grid_position > 0 AND res.final_position IS NOT NULL
             THEN res.grid_position - res.final_position ELSE NULL END,
        CASE WHEN d.dob IS NOT NULL
             THEN CONVERT(DECIMAL(4,1), ROUND(DATEDIFF(DAY, d.dob, sr.race_date) / 365.25, 1))
             ELSE NULL END
    FROM silver.results res
    INNER JOIN silver.races sr ON sr.race_id = res.race_id
    INNER JOIN gold.dim_race dr ON dr.race_id = sr.race_id
    INNER JOIN gold.dim_date dd ON dd.full_date = sr.race_date
    INNER JOIN gold.dim_driver d ON d.driver_id = res.driver_id
    INNER JOIN gold.dim_constructor co ON co.constructor_id = res.constructor_id
    INNER JOIN gold.dim_circuit ci ON ci.circuit_id = sr.circuit_id
    INNER JOIN gold.dim_status st ON st.status_id = res.status_id;

    INSERT INTO gold.fact_pit_stops
        (race_sk, date_sk, driver_sk, constructor_sk, circuit_sk,
         stop_number, lap_number, duration_ms, duration_sec)
    SELECT
        dr.race_sk,
        dd.date_sk,
        d.driver_sk,
        co.constructor_sk,
        ci.circuit_sk,
        ps.stop_number,
        ps.lap_number,
        ps.duration_ms,
        ps.duration_sec
    FROM silver.pit_stops ps
    INNER JOIN silver.races sr ON sr.race_id = ps.race_id
    INNER JOIN silver.results res ON res.race_id = ps.race_id AND res.driver_id = ps.driver_id
    INNER JOIN gold.dim_race dr ON dr.race_id = sr.race_id
    INNER JOIN gold.dim_date dd ON dd.full_date = sr.race_date
    INNER JOIN gold.dim_driver d ON d.driver_id = ps.driver_id
    INNER JOIN gold.dim_constructor co ON co.constructor_id = res.constructor_id
    INNER JOIN gold.dim_circuit ci ON ci.circuit_id = sr.circuit_id
    WHERE ps.stop_number >= 1 AND ps.lap_number >= 1
      AND ps.duration_ms > 0 AND ps.duration_sec > 0;
    GO

    PRINT 'ETL Formula 1 finalizado: BRONZE, SILVER y GOLD.';
    SELECT 'bronze.raw_results' AS tabla, COUNT_BIG(*) AS filas FROM bronze.raw_results
    UNION ALL SELECT 'silver.results', COUNT_BIG(*) FROM silver.results
    UNION ALL SELECT 'silver.quarantine_results', COUNT_BIG(*) FROM silver.quarantine_results
    UNION ALL SELECT 'gold.fact_race_results', COUNT_BIG(*) FROM gold.fact_race_results
    UNION ALL SELECT 'gold.fact_pit_stops', COUNT_BIG(*) FROM gold.fact_pit_stops;
    GO
  SQL
}

# 1. Grupo de recursos.
resource "azurerm_resource_group" "rg" {
  name     = "gr-ucb-formula-1"
  location = "centralus"
}

# 2. RAW: Storage Account y contenedor privado.
resource "azurerm_storage_account" "raw" {
  name                     = "stformula1raw69471774"
  resource_group_name      = azurerm_resource_group.rg.name
  location                 = azurerm_resource_group.rg.location
  account_tier             = "Standard"
  account_replication_type = "LRS"
  min_tls_version          = "TLS1_2"
  allow_nested_items_to_be_public = false

  tags = {
    proyecto = "formula-1"
    capa     = "raw"
  }
}

resource "azurerm_storage_container" "raw" {
  name                  = "raw"
  storage_account_name  = azurerm_storage_account.raw.name
  container_access_type = "private"
}

# Carga a Blob Storage solamente de los siete CSV que requiere Gold Parte 1.
resource "azurerm_storage_blob" "raw_csv" {
  for_each = local.raw_csv_files

  name                   = each.key
  storage_account_name   = azurerm_storage_account.raw.name
  storage_container_name = azurerm_storage_container.raw.name
  type                   = "Block"
  source                 = "${path.module}/${each.key}"
  content_type           = "text/csv"
}

# SAS de lectura temporal para que Azure SQL pueda importar los CSV desde Blob.
# El token no se muestra como output y se utiliza únicamente durante la carga.
data "azurerm_storage_account_sas" "raw" {
  connection_string = azurerm_storage_account.raw.primary_connection_string
  https_only        = true
  signed_version    = "2022-11-02"
  start             = formatdate("YYYY-MM-DD'T'HH:mm:ss'Z'", timeadd(timestamp(), "-10m"))
  expiry            = formatdate("YYYY-MM-DD'T'HH:mm:ss'Z'", timeadd(timestamp(), "48h"))

  resource_types {
    service   = false
    container = true
    object    = true
  }

  services {
    blob  = true
    queue = false
    table = false
    file  = false
  }

  permissions {
    read    = true
    write   = false
    delete  = false
    list    = true
    add     = false
    create  = false
    update  = false
    process = false
    tag     = false
    filter  = false
  }
}

# 3. BRONZE / SILVER / GOLD: Servidor y base de datos Azure SQL.
resource "azurerm_mssql_server" "sql_server" {
  name                         = "sql-ucb-server-formula1-69471774"
  resource_group_name          = azurerm_resource_group.rg.name
  location                     = azurerm_resource_group.rg.location
  version                      = "12.0"
  administrator_login          = "luis"
  administrator_login_password = "Wh1te-Sql"
  minimum_tls_version          = "1.2"
}

# Se conserva la regla de firewall de la plantilla para permitir sqlcmd desde el PC.
# Esta regla permite cualquier IPv4: limita su uso al tiempo de la práctica y ciérrala
# al terminar o reemplázala por una regla con la IP pública concreta del equipo.
resource "azurerm_mssql_firewall_rule" "allow_azure_services" {
  name             = "AllowAllWindowsAzureIps"
  server_id        = azurerm_mssql_server.sql_server.id
  start_ip_address = "0.0.0.0"
  end_ip_address   = "255.255.255.255"
}

resource "azurerm_mssql_firewall_rule" "allow_azure_services_explicit" {
  name             = "AllowAzureServices"
  server_id        = azurerm_mssql_server.sql_server.id
  start_ip_address = "0.0.0.0"
  end_ip_address   = "0.0.0.0"
}

resource "azurerm_mssql_database" "db" {
  for_each = toset(["dw_formula_1"])

  name                        = each.value
  server_id                   = azurerm_mssql_server.sql_server.id
  collation                   = "SQL_Latin1_General_CP1_CI_AS"
  sku_name                    = "GP_S_Gen5_1"
  max_size_gb                 = 32
  min_capacity                = 0.5
  auto_pause_delay_in_minutes = 60
}

# 4. ETL automatizado. Terraform sube los archivos a RAW, Azure SQL los importa
# directamente desde Blob a BRONZE, transforma y tipa en SILVER, y ejecuta el DDL
# proporcionado para crear el modelo estrella GOLD y cargar sus dos hechos.
resource "terraform_data" "dw_schema" {
  triggers_replace = [
    azurerm_mssql_database.db["dw_formula_1"].id,
    local.dw_seed_version,
    filesha256("${path.module}/capa_gold_parte1.sql"),
    filesha256("${path.module}/circuits.csv"),
    filesha256("${path.module}/constructors.csv"),
    filesha256("${path.module}/drivers.csv"),
    filesha256("${path.module}/races.csv"),
    filesha256("${path.module}/results.csv"),
    filesha256("${path.module}/status.csv"),
    filesha256("${path.module}/pit_stops.csv"),
    local.sql_bootstrap_version,
    sha256(local.sql_transform)
  ]

  depends_on = [
    azurerm_mssql_firewall_rule.allow_azure_services,
    azurerm_mssql_firewall_rule.allow_azure_services_explicit,
    azurerm_storage_blob.raw_csv
  ]

  lifecycle {
    precondition {
      condition = alltrue(concat(
        [fileexists("${path.module}/capa_gold_parte1.sql")],
        [for filename in keys(local.raw_csv_files) : fileexists("${path.module}/${filename}")]
      ))
      error_message = "Deben estar en la misma carpeta que main.tf los siete CSV requeridos y capa_gold_parte1.sql."
    }
  }

  provisioner "local-exec" {
    interpreter = ["PowerShell", "-NoProfile", "-NonInteractive", "-Command"]

    environment = {
      SQL_SERVER       = azurerm_mssql_server.sql_server.fully_qualified_domain_name
      SQL_DATABASE     = azurerm_mssql_database.db["dw_formula_1"].name
      SQL_USER         = azurerm_mssql_server.sql_server.administrator_login
      SQLCMDPASSWORD   = azurerm_mssql_server.sql_server.administrator_login_password
      SQL_BOOTSTRAP_GZIP = base64gzip(local.sql_bootstrap)
      SQL_TRANSFORM_GZIP = base64gzip(local.sql_transform)
      GOLD_DDL_PATH    = abspath("${path.module}/capa_gold_parte1.sql")
    }

    command = <<-POWERSHELL
      $ErrorActionPreference = "Stop"
      $sqlcmdCommand = Get-Command sqlcmd -ErrorAction SilentlyContinue | Select-Object -First 1
      $sqlcmdCandidates = @(
        "C:\Program Files\SqlCmd\sqlcmd.exe",
        "C:\Program Files\Microsoft SQL Server\Client SDK\ODBC\180\Tools\Binn\sqlcmd.exe",
        "C:\Program Files\Microsoft SQL Server\Client SDK\ODBC\170\Tools\Binn\sqlcmd.exe"
      )
      $sqlcmd = if ($sqlcmdCommand) { $sqlcmdCommand.Source } else { $sqlcmdCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1 }
      if (-not $sqlcmd) { throw "Instala sqlcmd y agrégalo al PATH antes de ejecutar Terraform." }

      $commonArgs = @("-S", $env:SQL_SERVER, "-d", $env:SQL_DATABASE, "-U", $env:SQL_USER, "-b", "-r", "1", "-l", "30")
      $connected = $false
      for ($attempt = 1; $attempt -le 18; $attempt++) {
        & $sqlcmd @commonArgs -Q "SET NOCOUNT ON; SELECT 1;" *> $null
        if ($LASTEXITCODE -eq 0) {
          $connected = $true
          break
        }
        Start-Sleep -Seconds 10
      }
      if (-not $connected) {
        throw "No se pudo conectar a Azure SQL. Revisa el firewall, las credenciales y que la base dw_formula_1 esté disponible."
      }

      $bootstrapPath = Join-Path $env:TEMP "formula1_bronze_load.sql"
      $transformPath = Join-Path $env:TEMP "formula1_silver_gold.sql"
      function Expand-SqlScript([string]$encodedText, [string]$destinationPath) {
        $compressedBytes = [Convert]::FromBase64String($encodedText)
        $memoryStream = [System.IO.MemoryStream]::new($compressedBytes)
        $gzipStream = [System.IO.Compression.GZipStream]::new($memoryStream, [System.IO.Compression.CompressionMode]::Decompress)
        $reader = [System.IO.StreamReader]::new($gzipStream, [System.Text.Encoding]::UTF8)
        $sqlText = $reader.ReadToEnd()
        $reader.Dispose()
        $memoryStream.Dispose()
        [System.IO.File]::WriteAllText($destinationPath, $sqlText, [System.Text.UTF8Encoding]::new($false))
      }
      Expand-SqlScript $env:SQL_BOOTSTRAP_GZIP $bootstrapPath
      Expand-SqlScript $env:SQL_TRANSFORM_GZIP $transformPath

      Write-Host "[1/3] RAW -> BRONZE: importando CSV desde Azure Blob Storage..."
      & $sqlcmd @commonArgs -i $bootstrapPath
      if ($LASTEXITCODE -ne 0) { throw "Falló la importación RAW -> BRONZE (sqlcmd $LASTEXITCODE)." }

      Write-Host "[2/3] Creando dimensiones y tablas de hechos según capa_gold_parte1.sql..."
      & $sqlcmd @commonArgs -i $env:GOLD_DDL_PATH
      if ($LASTEXITCODE -ne 0) { throw "Falló la ejecución de capa_gold_parte1.sql (sqlcmd $LASTEXITCODE)." }

      Write-Host "[3/3] BRONZE -> SILVER -> GOLD: limpiando, validando y cargando el modelo estrella..."
      & $sqlcmd @commonArgs -i $transformPath
      if ($LASTEXITCODE -ne 0) { throw "Falló la transformación SILVER -> GOLD (sqlcmd $LASTEXITCODE)." }

      Remove-Item -LiteralPath $bootstrapPath, $transformPath -Force -ErrorAction SilentlyContinue
      Write-Host "ETL Formula 1 completado en $env:SQL_DATABASE."
    POWERSHELL
  }
}


# 4. Azure Data Factory. Se conserva la región eastus de la plantilla original.
# El recurso se provisiona como servicio de integración; los pasos ETL actuales
# siguen ejecutándose mediante SQLCMD desde local-exec, no mediante un pipeline ADF.
resource "azurerm_data_factory" "adf" {
  name                = "adf-ucb-hospital-us-69471774"
  resource_group_name = azurerm_resource_group.rg.name
  location            = "eastus"
}

output "storage_account_name" {
  value       = azurerm_storage_account.raw.name
  description = "Storage Account de la capa RAW."
}

output "sql_server_fqdn" {
  value       = azurerm_mssql_server.sql_server.fully_qualified_domain_name
  description = "Servidor Azure SQL que contiene el Data Warehouse."
}

output "database_name" {
  value       = azurerm_mssql_database.db["dw_formula_1"].name
  description = "Base de datos de destino del modelo estrella."
}
