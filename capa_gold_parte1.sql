-- ============================================================================
-- CAPA GOLD - PARTE 1 (MODALIDAD INDIVIDUAL: 2 TABLAS DE HECHOS + 6 DIMENSIONES)
-- ============================================================================
-- Alcance:
--   - Esquemas: silver, gold
--   - Cuarentena: silver.quarantine_results
--   - Dimensiones requeridas (6): dim_date, dim_race, dim_driver,
--     dim_constructor, dim_circuit, dim_status
--   - Tablas de hechos (2): gold.fact_race_results, gold.fact_pit_stops
--
-- Idempotente (T-SQL / Azure SQL Database): seguro para re-ejecutar sin errores.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 0. ESQUEMAS
-- ----------------------------------------------------------------------------
IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = N'silver')
    EXEC(N'CREATE SCHEMA silver');
GO

IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = N'gold')
    EXEC(N'CREATE SCHEMA gold');
GO

-- ----------------------------------------------------------------------------
-- 1. TABLA DE CUARENTENA EN SILVER (RECHAZOS DE CALIDAD E INTEGRIDAD)
-- ----------------------------------------------------------------------------
IF OBJECT_ID(N'silver.quarantine_results', N'U') IS NULL
BEGIN
    CREATE TABLE silver.quarantine_results (
        quarantine_id      BIGINT IDENTITY(1,1) PRIMARY KEY,
        raw_result_id      VARCHAR(50)   NULL,
        raw_race_id        VARCHAR(50)   NULL,
        raw_driver_id      VARCHAR(50)   NULL,
        raw_constructor_id VARCHAR(50)   NULL,
        raw_points         VARCHAR(50)   NULL,
        quarantine_reason  VARCHAR(120)  NOT NULL,
        _source_file       VARCHAR(255)  NOT NULL,
        _rejected_at       DATETIME2(0)  NOT NULL DEFAULT SYSUTCDATETIME()
    );
END;
GO

-- ----------------------------------------------------------------------------
-- 2. DIMENSIONES CONFORMADAS REQUERIDAS POR fact_race_results Y fact_pit_stops
-- ----------------------------------------------------------------------------
IF OBJECT_ID(N'gold.dim_date', N'U') IS NULL
BEGIN
    CREATE TABLE gold.dim_date (
        date_sk           INT           NOT NULL PRIMARY KEY, -- Formato YYYYMMDD
        full_date         DATE          NOT NULL UNIQUE,
        [year]            SMALLINT      NOT NULL,
        decade            VARCHAR(10)   NOT NULL,             -- Ej: '2020s'
        [quarter]         TINYINT       NOT NULL CHECK ([quarter] BETWEEN 1 AND 4),
        [month]           TINYINT       NOT NULL CHECK ([month] BETWEEN 1 AND 12),
        month_name        VARCHAR(15)   NOT NULL,
        day_of_week       VARCHAR(15)   NOT NULL
    );
END;
GO

IF OBJECT_ID(N'gold.dim_race', N'U') IS NULL
BEGIN
    CREATE TABLE gold.dim_race (
        race_sk           INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        race_id           INT               NOT NULL UNIQUE,  -- Business Key (BK)
        season_year       SMALLINT          NOT NULL,
        round_number      TINYINT           NOT NULL,
        race_name         VARCHAR(120)      NOT NULL,
        race_date         DATE              NOT NULL,
        race_time_utc     TIME(0)           NULL
    );
END;
GO

IF OBJECT_ID(N'gold.dim_driver', N'U') IS NULL
BEGIN
    CREATE TABLE gold.dim_driver (
        driver_sk         INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        driver_id         INT               NOT NULL UNIQUE,  -- Business Key (BK)
        driver_ref        VARCHAR(60)       NOT NULL,
        permanent_number  SMALLINT          NULL,
        driver_code       CHAR(3)           NULL,
        forename          VARCHAR(60)       NOT NULL,
        surname           VARCHAR(60)       NOT NULL,
        full_name         VARCHAR(125)      NOT NULL,
        dob               DATE              NULL,
        nationality       VARCHAR(60)       NOT NULL DEFAULT 'Unknown'
    );
END;
GO

IF OBJECT_ID(N'gold.dim_constructor', N'U') IS NULL
BEGIN
    CREATE TABLE gold.dim_constructor (
        constructor_sk    INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        constructor_id    INT               NOT NULL UNIQUE,  -- Business Key (BK)
        constructor_ref   VARCHAR(60)       NOT NULL,
        constructor_name  VARCHAR(100)      NOT NULL,
        nationality       VARCHAR(60)       NOT NULL DEFAULT 'Unknown'
    );
END;
GO

IF OBJECT_ID(N'gold.dim_circuit', N'U') IS NULL
BEGIN
    CREATE TABLE gold.dim_circuit (
        circuit_sk        INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        circuit_id        INT               NOT NULL UNIQUE,  -- Business Key (BK)
        circuit_ref       VARCHAR(60)       NOT NULL,
        circuit_name      VARCHAR(120)      NOT NULL,
        [location]        VARCHAR(80)       NOT NULL,
        country           VARCHAR(60)       NOT NULL,
        latitude          DECIMAL(9,6)      NULL,
        longitude         DECIMAL(9,6)      NULL,
        altitude_m        INT               NULL
    );
END;
GO

IF OBJECT_ID(N'gold.dim_status', N'U') IS NULL
BEGIN
    CREATE TABLE gold.dim_status (
        status_sk          INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        status_id          INT               NOT NULL UNIQUE, -- Business Key (BK)
        status_description VARCHAR(80)       NOT NULL,
        status_category    VARCHAR(30)       NOT NULL,        -- Finished / Mechanical / Accident / Other
        is_finished_flag   BIT               NOT NULL
    );
END;
GO

-- ----------------------------------------------------------------------------
-- 3. TABLAS DE HECHOS - PARTE 1 (INDIVIDUAL)
-- ----------------------------------------------------------------------------
-- Dependencias de fact_race_results:
--   dim_race, dim_date, dim_driver, dim_constructor, dim_circuit, dim_status
IF OBJECT_ID(N'gold.fact_race_results', N'U') IS NULL
BEGIN
    CREATE TABLE gold.fact_race_results (
        result_sk              BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        result_id              INT                  NOT NULL UNIQUE, -- Dimensión degenerada (BK)
        race_sk                INT                  NOT NULL,
        date_sk                INT                  NOT NULL,
        driver_sk              INT                  NOT NULL,
        constructor_sk         INT                  NOT NULL,
        circuit_sk             INT                  NOT NULL,
        status_sk              INT                  NOT NULL,
        grid_position          SMALLINT             NOT NULL,
        final_position         SMALLINT             NULL,
        position_order         SMALLINT             NOT NULL,
        points                 DECIMAL(6,2)         NOT NULL CHECK (points >= 0),
        laps_completed         SMALLINT             NOT NULL DEFAULT 0,
        race_time_ms           BIGINT               NULL,
        fastest_lap_ms         INT                  NULL,
        fastest_lap_speed_kph  DECIMAL(6,3)         NULL,
        is_win                 TINYINT              NOT NULL CHECK (is_win IN (0, 1)),
        is_podium              TINYINT              NOT NULL CHECK (is_podium IN (0, 1)),
        is_dnf                 TINYINT              NOT NULL CHECK (is_dnf IN (0, 1)),
        positions_gained       SMALLINT             NULL,
        driver_age_at_race     DECIMAL(4,1)         NULL,
        _loaded_at             DATETIME2(0)         NOT NULL DEFAULT SYSUTCDATETIME(),

        CONSTRAINT fk_fact_results_race        FOREIGN KEY (race_sk)        REFERENCES gold.dim_race(race_sk),
        CONSTRAINT fk_fact_results_date        FOREIGN KEY (date_sk)        REFERENCES gold.dim_date(date_sk),
        CONSTRAINT fk_fact_results_driver      FOREIGN KEY (driver_sk)      REFERENCES gold.dim_driver(driver_sk),
        CONSTRAINT fk_fact_results_constructor FOREIGN KEY (constructor_sk) REFERENCES gold.dim_constructor(constructor_sk),
        CONSTRAINT fk_fact_results_circuit     FOREIGN KEY (circuit_sk)     REFERENCES gold.dim_circuit(circuit_sk),
        CONSTRAINT fk_fact_results_status      FOREIGN KEY (status_sk)      REFERENCES gold.dim_status(status_sk)
    );
END;
GO

-- Dependencias de fact_pit_stops:
--   dim_race, dim_date, dim_driver, dim_constructor, dim_circuit
IF OBJECT_ID(N'gold.fact_pit_stops', N'U') IS NULL
BEGIN
    CREATE TABLE gold.fact_pit_stops (
        pit_stop_sk       BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        race_sk           INT                  NOT NULL,
        date_sk           INT                  NOT NULL,
        driver_sk         INT                  NOT NULL,
        constructor_sk    INT                  NOT NULL,
        circuit_sk        INT                  NOT NULL,
        stop_number       TINYINT              NOT NULL CHECK (stop_number >= 1),
        lap_number        SMALLINT             NOT NULL CHECK (lap_number >= 1),
        duration_ms       INT                  NOT NULL CHECK (duration_ms > 0),
        duration_sec      DECIMAL(8,3)         NOT NULL,
        _loaded_at        DATETIME2(0)         NOT NULL DEFAULT SYSUTCDATETIME(),

        CONSTRAINT uq_fact_pit_stops_grain UNIQUE (race_sk, driver_sk, stop_number),
        CONSTRAINT fk_fact_pits_race        FOREIGN KEY (race_sk)        REFERENCES gold.dim_race(race_sk),
        CONSTRAINT fk_fact_pits_date        FOREIGN KEY (date_sk)        REFERENCES gold.dim_date(date_sk),
        CONSTRAINT fk_fact_pits_driver      FOREIGN KEY (driver_sk)      REFERENCES gold.dim_driver(driver_sk),
        CONSTRAINT fk_fact_pits_constructor FOREIGN KEY (constructor_sk) REFERENCES gold.dim_constructor(constructor_sk),
        CONSTRAINT fk_fact_pits_circuit     FOREIGN KEY (circuit_sk)     REFERENCES gold.dim_circuit(circuit_sk)
    );
END;
GO

-- ----------------------------------------------------------------------------
-- 4. ÍNDICES ANALÍTICOS - PARTE 1 (CONSUMO DESDE TABLEAU)
-- ----------------------------------------------------------------------------
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_fact_results_date' AND object_id = OBJECT_ID(N'gold.fact_race_results'))
    CREATE NONCLUSTERED INDEX ix_fact_results_date        ON gold.fact_race_results (date_sk) INCLUDE (points, is_win, is_podium, is_dnf);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_fact_results_constructor' AND object_id = OBJECT_ID(N'gold.fact_race_results'))
    CREATE NONCLUSTERED INDEX ix_fact_results_constructor ON gold.fact_race_results (constructor_sk, date_sk) INCLUDE (points, is_win);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_fact_results_driver' AND object_id = OBJECT_ID(N'gold.fact_race_results'))
    CREATE NONCLUSTERED INDEX ix_fact_results_driver      ON gold.fact_race_results (driver_sk, date_sk) INCLUDE (points, is_win, is_podium, positions_gained);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_fact_results_circuit' AND object_id = OBJECT_ID(N'gold.fact_race_results'))
    CREATE NONCLUSTERED INDEX ix_fact_results_circuit     ON gold.fact_race_results (circuit_sk) INCLUDE (fastest_lap_speed_kph);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_fact_pits_constructor' AND object_id = OBJECT_ID(N'gold.fact_pit_stops'))
    CREATE NONCLUSTERED INDEX ix_fact_pits_constructor    ON gold.fact_pit_stops (constructor_sk, date_sk) INCLUDE (duration_ms, duration_sec);
GO