-- =====================================================================================
--  RAQAM.UZ / ISFIDA — Islamic Finance Platform of Uzbekistan
--  Enterprise PostgreSQL schema (target: PostgreSQL 16+)
--
--  Файл содержит полный DDL: расширения, схемы, роли, домены, перечисления,
--  справочники, таблицы, ограничения, индексы, триггеры, представления,
--  материализованные представления, партиционирование, RLS-политики и гранты.
--
--  Стиль: snake_case, единственное число для таблиц, суррогатные ключи uuid v4,
--  временные метки timestamptz (UTC), денежные суммы numeric(18,2),
--  мультиязычность (ru/uz/en) — jsonb-поля *_i18n.
--
--  Порядок применения: файл идемпотентен на уровне CREATE ... IF NOT EXISTS,
--  но рассчитан на исполнение в чистой БД одной транзакцией.
-- =====================================================================================

\set ON_ERROR_STOP on
SET client_min_messages = warning;

-- =====================================================================================
-- 0. РАСШИРЕНИЯ
-- =====================================================================================
CREATE EXTENSION IF NOT EXISTS pgcrypto;      -- gen_random_uuid(), crypt()
CREATE EXTENSION IF NOT EXISTS citext;        -- регистронезависимые email/логины
CREATE EXTENSION IF NOT EXISTS pg_trgm;       -- нечёткий поиск по названиям
CREATE EXTENSION IF NOT EXISTS btree_gist;    -- EXCLUDE-ограничения по периодам
CREATE EXTENSION IF NOT EXISTS unaccent;
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;

-- =====================================================================================
-- 1. СХЕМЫ
-- =====================================================================================
CREATE SCHEMA IF NOT EXISTS ref;        -- справочники и классификаторы
CREATE SCHEMA IF NOT EXISTS iam;        -- пользователи, роли, доступ, сессии
CREATE SCHEMA IF NOT EXISTS org;        -- финансовые организации, окна, шариатские советы
CREATE SCHEMA IF NOT EXISTS catalog;    -- продукты/предложения, условия, модерация
CREATE SCHEMA IF NOT EXISTS crm;        -- клиенты, анкеты, заявки, сделки
CREATE SCHEMA IF NOT EXISTS market;     -- ставки, котировки, рыночная аналитика
CREATE SCHEMA IF NOT EXISTS regulatory; -- законодательство, стандарты AAOIFI, фетвы
CREATE SCHEMA IF NOT EXISTS content;    -- образование, библиотека, вакансии, новости
CREATE SCHEMA IF NOT EXISTS ops;        -- файлы, уведомления, интеграции, ETL
CREATE SCHEMA IF NOT EXISTS audit;      -- журнал изменений и действий
CREATE SCHEMA IF NOT EXISTS analytics;  -- события, витрины, агрегаты

COMMENT ON SCHEMA ref        IS 'Справочники: регионы, отрасли, валюты, типы исламских контрактов';
COMMENT ON SCHEMA iam        IS 'Identity & Access Management: пользователи, роли, права, сессии';
COMMENT ON SCHEMA org        IS 'Финансовые организации, исламские окна, лицензии, шариатские советы';
COMMENT ON SCHEMA catalog    IS 'Каталог продуктов и опубликованных предложений с версионированием';
COMMENT ON SCHEMA crm        IS 'Клиентские профили, анкеты, подбор, лиды и заявки';
COMMENT ON SCHEMA market     IS 'Наблюдения ставок, наценок и объёмов рынка';
COMMENT ON SCHEMA regulatory IS 'Нормативные акты, шариатские стандарты, заключения и фетвы';
COMMENT ON SCHEMA content    IS 'Образование, электронная библиотека, вакансии, новости, экосистема';
COMMENT ON SCHEMA ops        IS 'Операционная инфраструктура: файлы, уведомления, интеграции, ETL';
COMMENT ON SCHEMA audit      IS 'Аудит изменений данных и действий пользователей';
COMMENT ON SCHEMA analytics  IS 'Поведенческие события и аналитические витрины';

-- =====================================================================================
-- 2. РОЛИ БАЗЫ ДАННЫХ
-- =====================================================================================
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'raqam_owner') THEN
    CREATE ROLE raqam_owner NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'raqam_app') THEN
    CREATE ROLE raqam_app NOLOGIN;      -- прикладной сервис (backend API)
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'raqam_etl') THEN
    CREATE ROLE raqam_etl NOLOGIN;      -- загрузка данных из внешних источников
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'raqam_analyst') THEN
    CREATE ROLE raqam_analyst NOLOGIN;  -- аналитика, только чтение витрин
  END IF;
END
$$;

-- =====================================================================================
-- 3. ДОМЕНЫ И ОБЩИЕ ТИПЫ
-- =====================================================================================
CREATE DOMAIN ref.email       AS citext CHECK (VALUE ~ '^[^@\s]+@[^@\s]+\.[a-z]{2,}$');
CREATE DOMAIN ref.phone_e164  AS text   CHECK (VALUE ~ '^\+[1-9][0-9]{7,14}$');
CREATE DOMAIN ref.url         AS text   CHECK (VALUE ~* '^https?://[^\s]+$');
CREATE DOMAIN ref.slug        AS text   CHECK (VALUE ~ '^[a-z0-9]+(-[a-z0-9]+)*$');
CREATE DOMAIN ref.tin_uz      AS text   CHECK (VALUE ~ '^[0-9]{9}$');            -- ИНН РУз
CREATE DOMAIN ref.money       AS numeric(18,2);
CREATE DOMAIN ref.rate_pct    AS numeric(7,4) CHECK (VALUE >= 0 AND VALUE <= 200);
CREATE DOMAIN ref.share_pct   AS numeric(5,2) CHECK (VALUE >= 0 AND VALUE <= 100);

COMMENT ON DOMAIN ref.rate_pct IS 'Годовая ставка/наценка в процентах, до 4 знаков';

-- Перечисления --------------------------------------------------------------
CREATE TYPE ref.locale_code       AS ENUM ('ru', 'uz', 'uz_cyrl', 'en');
CREATE TYPE ref.entity_status     AS ENUM ('draft','active','suspended','archived');
CREATE TYPE ref.moderation_status AS ENUM ('draft','submitted','in_review','changes_requested','approved','rejected','published','withdrawn','expired');
CREATE TYPE ref.org_kind          AS ENUM ('bank','islamic_window','mfo','leasing','takaful','investment','fintech','consulting','audit','education','association','regulator');
CREATE TYPE ref.client_kind       AS ENUM ('individual','sole_proprietor','legal_entity');
CREATE TYPE ref.client_goal       AS ENUM ('financing','investment','both');
CREATE TYPE ref.lead_status       AS ENUM ('new','sent_to_org','viewed','in_progress','docs_requested','approved','declined','contract_signed','cancelled','expired');
CREATE TYPE ref.rate_basis        AS ENUM ('fixed','floating','negotiable','profit_share');
CREATE TYPE ref.benchmark_code    AS ENUM ('none','SOFR','LIBOR','CBU_KEY','IIBR');
CREATE TYPE ref.shariah_verdict   AS ENUM ('compliant','compliant_with_conditions','under_review','non_compliant');
CREATE TYPE ref.doc_kind          AS ENUM ('law','decree','regulation','cbu_act','aaoifi_standard','ifsb_standard','fatwa','shariah_opinion','internal_policy','contract_template','report');
CREATE TYPE ref.content_kind      AS ENUM ('book','journal','article','standard','video','podcast','research','glossary','presentation');
CREATE TYPE ref.job_kind          AS ENUM ('full_time','part_time','contract','internship','remote');
CREATE TYPE ref.notify_channel    AS ENUM ('email','sms','telegram','push','in_app');
CREATE TYPE ref.audit_action      AS ENUM ('insert','update','delete','login','logout','export','moderate','impersonate');

-- =====================================================================================
-- 4. ОБЩИЕ ФУНКЦИИ И ТРИГГЕРЫ
-- =====================================================================================
CREATE OR REPLACE FUNCTION ops.set_updated_at() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

-- Текущий пользователь приложения (устанавливается backend-ом через SET LOCAL)
CREATE OR REPLACE FUNCTION ops.current_actor() RETURNS uuid
LANGUAGE plpgsql STABLE AS $$
DECLARE v text;
BEGIN
  v := current_setting('app.user_id', true);
  IF v IS NULL OR v = '' THEN RETURN NULL; END IF;
  RETURN v::uuid;
EXCEPTION WHEN others THEN RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION ops.current_org() RETURNS uuid
LANGUAGE plpgsql STABLE AS $$
DECLARE v text;
BEGIN
  v := current_setting('app.org_id', true);
  IF v IS NULL OR v = '' THEN RETURN NULL; END IF;
  RETURN v::uuid;
EXCEPTION WHEN others THEN RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION ops.is_platform_staff() RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT coalesce(current_setting('app.is_staff', true)::boolean, false);
$$;

-- Универсальный аудит изменений (навешивается на критичные таблицы)
CREATE OR REPLACE FUNCTION audit.log_change() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  v_old jsonb;
  v_new jsonb;
  v_pk  uuid;
BEGIN
  IF TG_OP = 'DELETE' THEN
    v_old := to_jsonb(OLD); v_new := NULL;
  ELSIF TG_OP = 'INSERT' THEN
    v_old := NULL; v_new := to_jsonb(NEW);
  ELSE
    v_old := to_jsonb(OLD); v_new := to_jsonb(NEW);
    IF v_old = v_new THEN RETURN NEW; END IF;
  END IF;

  v_pk := coalesce((v_new ->> 'id')::uuid, (v_old ->> 'id')::uuid);

  INSERT INTO audit.change_log (schema_name, table_name, row_id, action, actor_id, old_data, new_data)
  VALUES (TG_TABLE_SCHEMA, TG_TABLE_NAME, v_pk, lower(TG_OP)::ref.audit_action,
          ops.current_actor(), v_old, v_new);

  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;

-- =====================================================================================
-- 5. СПРАВОЧНИКИ (schema ref)
-- =====================================================================================
CREATE TABLE ref.currency (
  code         char(3) PRIMARY KEY,                      -- ISO-4217: UZS, USD, EUR
  name_i18n    jsonb   NOT NULL,
  minor_unit   smallint NOT NULL DEFAULT 2,
  is_active    boolean NOT NULL DEFAULT true
);

CREATE TABLE ref.region (
  id          smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  code        ref.slug NOT NULL UNIQUE,                  -- tashkent-city, andijan, ...
  name_i18n   jsonb    NOT NULL,
  soato       text,                                      -- код СОАТО
  is_country_wide boolean NOT NULL DEFAULT false,
  sort_order  smallint NOT NULL DEFAULT 100
);
COMMENT ON TABLE ref.region IS 'Регионы Узбекистана + псевдо-регион «Вся страна»';

CREATE TABLE ref.industry (
  id          smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  code        ref.slug NOT NULL UNIQUE,
  parent_id   smallint REFERENCES ref.industry(id),
  name_i18n   jsonb    NOT NULL,
  oked        text,                                      -- код ОКЭД
  halal_sensitive boolean NOT NULL DEFAULT false
);

-- Типы исламских контрактов (мурабаха, иджара, мушарака, мудараба, вакала, ...)
CREATE TABLE ref.contract_type (
  id             smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  code           ref.slug NOT NULL UNIQUE,               -- murabaha, ijara, musharaka
  name_i18n      jsonb    NOT NULL,
  name_ar        text,
  family         text     NOT NULL CHECK (family IN ('sale','lease','partnership','agency','deposit','insurance','securities')),
  is_financing   boolean  NOT NULL DEFAULT true,         -- финансирование vs размещение капитала
  aaoifi_ss_ref  text,                                   -- ссылка на Shariah Standard AAOIFI
  description_i18n jsonb,
  sort_order     smallint NOT NULL DEFAULT 100
);
COMMENT ON TABLE ref.contract_type IS 'Классификатор исламских контрактов; основа типизации продуктов';

CREATE TABLE ref.client_segment (
  id        smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  code      ref.slug NOT NULL UNIQUE,                    -- retail, sme, corporate, investor
  name_i18n jsonb    NOT NULL
);

CREATE TABLE ref.collateral_type (
  id        smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  code      ref.slug NOT NULL UNIQUE,
  name_i18n jsonb    NOT NULL
);

CREATE TABLE ref.purpose (
  id        smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  code      ref.slug NOT NULL UNIQUE,                    -- working-capital, equipment, auto, real-estate
  name_i18n jsonb    NOT NULL
);

CREATE TABLE ref.tag (
  id        integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  code      ref.slug NOT NULL UNIQUE,
  name_i18n jsonb   NOT NULL,
  scope     text    NOT NULL DEFAULT 'general'
);

CREATE TABLE ref.fx_rate (
  currency_code char(3) NOT NULL REFERENCES ref.currency(code),
  rate_date     date    NOT NULL,
  rate_to_uzs   numeric(18,6) NOT NULL CHECK (rate_to_uzs > 0),
  source        text    NOT NULL DEFAULT 'CBU',
  PRIMARY KEY (currency_code, rate_date)
);

-- =====================================================================================
-- 6. IAM — ПОЛЬЗОВАТЕЛИ И ДОСТУП (schema iam)
-- =====================================================================================
CREATE TABLE iam.app_user (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email             ref.email UNIQUE,
  phone             ref.phone_e164 UNIQUE,
  password_hash     text,
  full_name         text NOT NULL,
  preferred_locale  ref.locale_code NOT NULL DEFAULT 'ru',
  avatar_file_id    uuid,
  is_platform_staff boolean NOT NULL DEFAULT false,
  status            ref.entity_status NOT NULL DEFAULT 'active',
  email_verified_at timestamptz,
  phone_verified_at timestamptz,
  mfa_enabled       boolean NOT NULL DEFAULT false,
  mfa_secret        text,
  last_login_at     timestamptz,
  failed_login_count smallint NOT NULL DEFAULT 0,
  locked_until      timestamptz,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  deleted_at        timestamptz,
  CONSTRAINT user_contact_required CHECK (email IS NOT NULL OR phone IS NOT NULL)
);
COMMENT ON TABLE iam.app_user IS 'Единая учётная запись: клиент, сотрудник организации или сотрудник платформы';

CREATE INDEX ON iam.app_user (status) WHERE deleted_at IS NULL;
CREATE INDEX ON iam.app_user USING gin (full_name gin_trgm_ops);

CREATE TABLE iam.role (
  id          smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  code        ref.slug NOT NULL UNIQUE,   -- client, investor, org_admin, org_manager, shariah_officer, moderator, platform_admin
  name_i18n   jsonb NOT NULL,
  scope       text  NOT NULL CHECK (scope IN ('platform','organization','client')),
  is_system   boolean NOT NULL DEFAULT false
);

CREATE TABLE iam.permission (
  id        integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  code      text NOT NULL UNIQUE,          -- offer.publish, lead.read, moderation.decide
  name_i18n jsonb NOT NULL,
  module    text NOT NULL
);

CREATE TABLE iam.role_permission (
  role_id       smallint NOT NULL REFERENCES iam.role(id) ON DELETE CASCADE,
  permission_id integer  NOT NULL REFERENCES iam.permission(id) ON DELETE CASCADE,
  PRIMARY KEY (role_id, permission_id)
);

-- Назначение роли: глобально (organization_id IS NULL) либо в контексте организации
CREATE TABLE iam.user_role (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id         uuid NOT NULL REFERENCES iam.app_user(id) ON DELETE CASCADE,
  role_id         smallint NOT NULL REFERENCES iam.role(id),
  organization_id uuid,                                   -- FK добавляется после org.organization
  granted_by      uuid REFERENCES iam.app_user(id),
  granted_at      timestamptz NOT NULL DEFAULT now(),
  expires_at      timestamptz,
  CONSTRAINT user_role_period CHECK (expires_at IS NULL OR expires_at > granted_at)
);
CREATE UNIQUE INDEX user_role_uq ON iam.user_role (user_id, role_id, coalesce(organization_id, '00000000-0000-0000-0000-000000000000'::uuid));

CREATE TABLE iam.session (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        uuid NOT NULL REFERENCES iam.app_user(id) ON DELETE CASCADE,
  refresh_token_hash text NOT NULL UNIQUE,
  ip             inet,
  user_agent     text,
  device_label   text,
  created_at     timestamptz NOT NULL DEFAULT now(),
  last_seen_at   timestamptz NOT NULL DEFAULT now(),
  expires_at     timestamptz NOT NULL,
  revoked_at     timestamptz
);
CREATE INDEX ON iam.session (user_id) WHERE revoked_at IS NULL;

CREATE TABLE iam.otp_code (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid REFERENCES iam.app_user(id) ON DELETE CASCADE,
  destination text NOT NULL,
  channel     ref.notify_channel NOT NULL,
  code_hash   text NOT NULL,
  purpose     text NOT NULL,
  attempts    smallint NOT NULL DEFAULT 0,
  expires_at  timestamptz NOT NULL,
  consumed_at timestamptz,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON iam.otp_code (destination, purpose) WHERE consumed_at IS NULL;

CREATE TABLE iam.api_client (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid,
  name          text NOT NULL,
  client_secret_hash text NOT NULL,
  scopes        text[] NOT NULL DEFAULT '{}',
  rate_limit_rpm integer NOT NULL DEFAULT 600,
  status        ref.entity_status NOT NULL DEFAULT 'active',
  created_at    timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE iam.api_client IS 'Машинные клиенты партнёрских интеграций (выгрузка ставок, синхронизация продуктов)';

-- =====================================================================================
-- 7. ОРГАНИЗАЦИИ (schema org)
-- =====================================================================================
CREATE TABLE org.organization (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  slug              ref.slug NOT NULL UNIQUE,
  legal_name        text NOT NULL,
  short_name        text NOT NULL,
  brand_name_i18n   jsonb,
  initials          text,                                  -- бейдж в интерфейсе: HB, AL, ML
  kind              ref.org_kind NOT NULL,
  tin               ref.tin_uz UNIQUE,
  registration_no   text,
  founded_on        date,
  islamic_since     date,                                  -- дата запуска исламского окна/деятельности
  is_islamic_window boolean NOT NULL DEFAULT false,
  parent_org_id     uuid REFERENCES org.organization(id),  -- банк-владелец окна, группа
  hq_region_id      smallint REFERENCES ref.region(id),
  address           text,
  website           ref.url,
  email             ref.email,
  phone             ref.phone_e164,
  logo_file_id      uuid,
  description_i18n  jsonb,
  ownership_note    text,                                  -- «инвестор — ICD», «группа Mikro Kapital»
  employees_count   integer CHECK (employees_count >= 0),
  status            ref.entity_status NOT NULL DEFAULT 'draft',
  is_verified       boolean NOT NULL DEFAULT false,
  verified_at       timestamptz,
  data_quality_score numeric(4,2) CHECK (data_quality_score BETWEEN 0 AND 10),
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  deleted_at        timestamptz,
  search_tsv        tsvector GENERATED ALWAYS AS (
                      to_tsvector('simple', coalesce(legal_name,'') || ' ' || coalesce(short_name,'') || ' ' || coalesce(ownership_note,''))
                    ) STORED,
  CONSTRAINT org_window_needs_parent CHECK (NOT is_islamic_window OR parent_org_id IS NOT NULL OR kind = 'islamic_window')
);
COMMENT ON TABLE org.organization IS 'Банки, исламские окна, МФО, лизинг, такафул, консалтинг и аудит';
CREATE INDEX ON org.organization (kind, status) WHERE deleted_at IS NULL;
CREATE INDEX ON org.organization USING gin (search_tsv);
CREATE INDEX ON org.organization USING gin (short_name gin_trgm_ops);

ALTER TABLE iam.user_role
  ADD CONSTRAINT user_role_org_fk FOREIGN KEY (organization_id) REFERENCES org.organization(id) ON DELETE CASCADE;
ALTER TABLE iam.api_client
  ADD CONSTRAINT api_client_org_fk FOREIGN KEY (organization_id) REFERENCES org.organization(id) ON DELETE CASCADE;

CREATE TABLE org.organization_license (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES org.organization(id) ON DELETE CASCADE,
  license_no      text NOT NULL,
  issuer          text NOT NULL DEFAULT 'ЦБ РУз',
  license_kind    text NOT NULL,
  issued_on       date NOT NULL,
  valid_until     date,
  document_file_id uuid,
  status          ref.entity_status NOT NULL DEFAULT 'active',
  UNIQUE (organization_id, license_no),
  CONSTRAINT license_period CHECK (valid_until IS NULL OR valid_until >= issued_on)
);

CREATE TABLE org.branch (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES org.organization(id) ON DELETE CASCADE,
  name            text NOT NULL,
  region_id       smallint NOT NULL REFERENCES ref.region(id),
  address         text,
  phone           ref.phone_e164,
  geo_lat         numeric(9,6),
  geo_lon         numeric(9,6),
  is_islamic_desk boolean NOT NULL DEFAULT false,
  status          ref.entity_status NOT NULL DEFAULT 'active'
);
CREATE INDEX ON org.branch (organization_id, region_id);

CREATE TABLE org.contact (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES org.organization(id) ON DELETE CASCADE,
  full_name       text NOT NULL,
  position        text,
  email           ref.email,
  phone           ref.phone_e164,
  telegram        text,
  is_public       boolean NOT NULL DEFAULT false,
  purpose         text                                    -- «продукты», «партнёрство», «пресса»
);

CREATE TABLE org.channel (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid REFERENCES org.organization(id) ON DELETE CASCADE,
  platform        text NOT NULL CHECK (platform IN ('telegram','instagram','youtube','facebook','linkedin','website')),
  handle          text NOT NULL,
  url             ref.url,
  subscribers     integer CHECK (subscribers >= 0),
  checked_at      timestamptz,
  UNIQUE (platform, handle)
);
COMMENT ON TABLE org.channel IS 'Каналы организаций (в т.ч. телеграм-каналы ММТ, лизинга и страхования)';

-- Шариатский совет / совет экспертов ----------------------------------------
CREATE TABLE org.shariah_board (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES org.organization(id) ON DELETE CASCADE,
  name            text NOT NULL,
  established_on  date,
  charter_file_id uuid,
  status          ref.entity_status NOT NULL DEFAULT 'active',
  UNIQUE (organization_id, name)
);

CREATE TABLE org.shariah_scholar (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  full_name      text NOT NULL,
  country        text,
  bio_i18n       jsonb,
  credentials    text[],                                   -- CSAA, PhD, AAOIFI-сертификаты
  photo_file_id  uuid,
  created_at     timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE org.shariah_board_member (
  board_id    uuid NOT NULL REFERENCES org.shariah_board(id) ON DELETE CASCADE,
  scholar_id  uuid NOT NULL REFERENCES org.shariah_scholar(id) ON DELETE CASCADE,
  role        text NOT NULL DEFAULT 'member' CHECK (role IN ('chairman','deputy','member','secretary','external_advisor')),
  from_date   date NOT NULL,
  to_date     date,
  PRIMARY KEY (board_id, scholar_id, from_date),
  CONSTRAINT board_member_period CHECK (to_date IS NULL OR to_date > from_date)
);

-- Заявка организации на подключение кабинета партнёра (3 шага онбординга)
CREATE TABLE org.partner_application (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id   uuid REFERENCES org.organization(id) ON DELETE SET NULL,
  applicant_user_id uuid REFERENCES iam.app_user(id),
  legal_name        text NOT NULL,
  tin               ref.tin_uz NOT NULL,
  kind              ref.org_kind NOT NULL,
  contact_name      text NOT NULL,
  contact_email     ref.email NOT NULL,
  contact_phone     ref.phone_e164,
  current_step      smallint NOT NULL DEFAULT 1 CHECK (current_step BETWEEN 1 AND 3),
  payload           jsonb NOT NULL DEFAULT '{}'::jsonb,     -- ответы шагов анкеты
  status            ref.moderation_status NOT NULL DEFAULT 'draft',
  reviewer_id       uuid REFERENCES iam.app_user(id),
  review_note       text,
  submitted_at      timestamptz,
  decided_at        timestamptz,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON org.partner_application (status, submitted_at DESC);

-- =====================================================================================
-- 8. КАТАЛОГ ПРОДУКТОВ И ПРЕДЛОЖЕНИЙ (schema catalog)
-- =====================================================================================
-- product        — «продуктовая линейка» организации (стабильная сущность)
-- offer_version  — версия условий, проходящая модерацию и публикацию
-- offer          — текущая опубликованная версия (материализованный указатель)
CREATE TABLE catalog.product (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  public_code      text NOT NULL UNIQUE,                   -- OF-2026-0147
  organization_id  uuid NOT NULL REFERENCES org.organization(id) ON DELETE CASCADE,
  contract_type_id smallint NOT NULL REFERENCES ref.contract_type(id),
  slug             ref.slug NOT NULL,
  name_i18n        jsonb NOT NULL,
  summary_i18n     jsonb,
  description_i18n jsonb,
  is_deposit_side  boolean NOT NULL DEFAULT false,          -- размещение капитала (мудараба/вакала) vs финансирование
  status           ref.entity_status NOT NULL DEFAULT 'draft',
  owner_user_id    uuid REFERENCES iam.app_user(id),
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  deleted_at       timestamptz,
  UNIQUE (organization_id, slug)
);
CREATE INDEX ON catalog.product (organization_id, contract_type_id) WHERE deleted_at IS NULL;

CREATE TABLE catalog.offer_version (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id         uuid NOT NULL REFERENCES catalog.product(id) ON DELETE CASCADE,
  version_no         integer NOT NULL,
  status             ref.moderation_status NOT NULL DEFAULT 'draft',

  -- Финансовые условия
  currency_code      char(3) NOT NULL REFERENCES ref.currency(code),
  rate_basis         ref.rate_basis NOT NULL DEFAULT 'fixed',
  benchmark          ref.benchmark_code NOT NULL DEFAULT 'none',
  margin_min_pct     ref.rate_pct,
  margin_max_pct     ref.rate_pct,
  benchmark_spread   ref.rate_pct,                          -- «SOFR + 8»
  profit_share_client_pct ref.share_pct,                    -- доля инвестора в мудараба
  expected_return_pct     ref.rate_pct,                     -- ожидаемая доходность размещения
  amount_min         ref.money CHECK (amount_min >= 0),
  amount_max         ref.money,
  term_min_months    smallint CHECK (term_min_months > 0),
  term_max_months    smallint,
  down_payment_pct   ref.share_pct,
  arrangement_fee_pct ref.share_pct,
  early_settlement   text,
  late_payment_policy text,                                 -- благотворительный штраф вместо пени
  decision_sla_days  smallint CHECK (decision_sla_days >= 0),
  takaful_required   boolean NOT NULL DEFAULT false,
  takaful_note       text,
  requires_collateral boolean NOT NULL DEFAULT false,

  -- Шариатская часть
  shariah_verdict    ref.shariah_verdict NOT NULL DEFAULT 'under_review',
  shariah_board_id   uuid REFERENCES org.shariah_board(id),
  shariah_doc_no     text,
  shariah_valid_until date,
  shariah_notes_i18n jsonb,

  -- Прочее
  process_steps      jsonb NOT NULL DEFAULT '[]'::jsonb,     -- шаги сделки для карточки продукта
  required_documents jsonb NOT NULL DEFAULT '[]'::jsonb,
  eligibility_rules  jsonb NOT NULL DEFAULT '{}'::jsonb,     -- машиночитаемые правила подбора
  external_url       ref.url,
  source_note        text,                                   -- «источник данных: сайт банка»

  created_by         uuid REFERENCES iam.app_user(id),
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now(),
  submitted_at       timestamptz,
  published_at       timestamptz,
  effective_from     date,
  effective_to       date,

  UNIQUE (product_id, version_no),
  CONSTRAINT margin_order      CHECK (margin_max_pct IS NULL OR margin_min_pct IS NULL OR margin_max_pct >= margin_min_pct),
  CONSTRAINT amount_order      CHECK (amount_max IS NULL OR amount_min IS NULL OR amount_max >= amount_min),
  CONSTRAINT term_order        CHECK (term_max_months IS NULL OR term_min_months IS NULL OR term_max_months >= term_min_months),
  CONSTRAINT effective_order   CHECK (effective_to IS NULL OR effective_from IS NULL OR effective_to >= effective_from),
  CONSTRAINT published_needs_ts CHECK (status <> 'published' OR published_at IS NOT NULL),
  CONSTRAINT floating_needs_benchmark CHECK (rate_basis <> 'floating' OR benchmark <> 'none')
);
COMMENT ON TABLE catalog.offer_version IS 'Версия условий предложения; публикуется только после решения модератора платформы';
CREATE INDEX ON catalog.offer_version (product_id, status);
CREATE INDEX ON catalog.offer_version (status, submitted_at) WHERE status IN ('submitted','in_review','changes_requested');
CREATE INDEX ON catalog.offer_version (shariah_valid_until) WHERE shariah_valid_until IS NOT NULL;

-- Не более одной опубликованной версии продукта в один момент времени
CREATE UNIQUE INDEX offer_version_one_published
  ON catalog.offer_version (product_id) WHERE status = 'published';

CREATE TABLE catalog.offer_segment (
  offer_version_id uuid     NOT NULL REFERENCES catalog.offer_version(id) ON DELETE CASCADE,
  segment_id       smallint NOT NULL REFERENCES ref.client_segment(id),
  PRIMARY KEY (offer_version_id, segment_id)
);

CREATE TABLE catalog.offer_region (
  offer_version_id uuid     NOT NULL REFERENCES catalog.offer_version(id) ON DELETE CASCADE,
  region_id        smallint NOT NULL REFERENCES ref.region(id),
  PRIMARY KEY (offer_version_id, region_id)
);

CREATE TABLE catalog.offer_industry (
  offer_version_id uuid     NOT NULL REFERENCES catalog.offer_version(id) ON DELETE CASCADE,
  industry_id      smallint NOT NULL REFERENCES ref.industry(id),
  is_excluded      boolean  NOT NULL DEFAULT false,
  PRIMARY KEY (offer_version_id, industry_id)
);

CREATE TABLE catalog.offer_purpose (
  offer_version_id uuid     NOT NULL REFERENCES catalog.offer_version(id) ON DELETE CASCADE,
  purpose_id       smallint NOT NULL REFERENCES ref.purpose(id),
  PRIMARY KEY (offer_version_id, purpose_id)
);

CREATE TABLE catalog.offer_collateral (
  offer_version_id uuid     NOT NULL REFERENCES catalog.offer_version(id) ON DELETE CASCADE,
  collateral_type_id smallint NOT NULL REFERENCES ref.collateral_type(id),
  min_coverage_pct ref.share_pct,
  PRIMARY KEY (offer_version_id, collateral_type_id)
);

CREATE TABLE catalog.offer_fee (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  offer_version_id uuid NOT NULL REFERENCES catalog.offer_version(id) ON DELETE CASCADE,
  code             ref.slug NOT NULL,
  name_i18n        jsonb NOT NULL,
  amount_fixed     ref.money,
  amount_pct       ref.share_pct,
  currency_code    char(3) REFERENCES ref.currency(code),
  note             text,
  UNIQUE (offer_version_id, code),
  CONSTRAINT fee_value_present CHECK (amount_fixed IS NOT NULL OR amount_pct IS NOT NULL)
);

-- Текущая витрина предложений (обновляется при публикации версии)
CREATE TABLE catalog.offer (
  product_id        uuid PRIMARY KEY REFERENCES catalog.product(id) ON DELETE CASCADE,
  offer_version_id  uuid NOT NULL UNIQUE REFERENCES catalog.offer_version(id) ON DELETE CASCADE,
  organization_id   uuid NOT NULL REFERENCES org.organization(id) ON DELETE CASCADE,
  contract_type_id  smallint NOT NULL REFERENCES ref.contract_type(id),
  display_name      text NOT NULL,
  margin_min_pct    ref.rate_pct,
  margin_max_pct    ref.rate_pct,
  amount_min        ref.money,
  amount_max        ref.money,
  currency_code     char(3) NOT NULL REFERENCES ref.currency(code),
  term_min_months   smallint,
  term_max_months   smallint,
  shariah_verdict   ref.shariah_verdict NOT NULL,
  is_featured       boolean NOT NULL DEFAULT false,
  popularity_score  numeric(8,3) NOT NULL DEFAULT 0,
  published_at      timestamptz NOT NULL,
  updated_at        timestamptz NOT NULL DEFAULT now(),
  search_tsv        tsvector GENERATED ALWAYS AS (to_tsvector('simple', coalesce(display_name,''))) STORED
);
COMMENT ON TABLE catalog.offer IS 'Денормализованная витрина маркетплейса: одна строка на опубликованный продукт';
CREATE INDEX ON catalog.offer (contract_type_id, margin_min_pct);
CREATE INDEX ON catalog.offer (organization_id);
CREATE INDEX ON catalog.offer (is_featured, popularity_score DESC);
CREATE INDEX ON catalog.offer USING gin (search_tsv);

-- Журнал модерации ----------------------------------------------------------
CREATE TABLE catalog.moderation_case (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  offer_version_id uuid NOT NULL REFERENCES catalog.offer_version(id) ON DELETE CASCADE,
  assignee_id      uuid REFERENCES iam.app_user(id),
  status           ref.moderation_status NOT NULL DEFAULT 'submitted',
  priority         smallint NOT NULL DEFAULT 3 CHECK (priority BETWEEN 1 AND 5),
  due_at           timestamptz,
  opened_at        timestamptz NOT NULL DEFAULT now(),
  closed_at        timestamptz,
  decision_note    text,
  checklist        jsonb NOT NULL DEFAULT '{}'::jsonb      -- пункты проверки: лицензия, фетва, ставки, документы
);
CREATE INDEX ON catalog.moderation_case (status, due_at);

CREATE TABLE catalog.moderation_event (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  moderation_case_id uuid NOT NULL REFERENCES catalog.moderation_case(id) ON DELETE CASCADE,
  actor_id           uuid REFERENCES iam.app_user(id),
  from_status        ref.moderation_status,
  to_status          ref.moderation_status NOT NULL,
  comment            text,
  created_at         timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON catalog.moderation_event (moderation_case_id, created_at);

-- =====================================================================================
-- 9. КЛИЕНТЫ, АНКЕТЫ, ПОДБОР И ЗАЯВКИ (schema crm)
-- =====================================================================================
CREATE TABLE crm.client (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        uuid NOT NULL REFERENCES iam.app_user(id) ON DELETE CASCADE,
  kind           ref.client_kind NOT NULL,
  goal           ref.client_goal NOT NULL DEFAULT 'financing',
  display_name   text NOT NULL,                            -- ООО «Silk Agro» / ФИО
  tin            ref.tin_uz,
  region_id      smallint REFERENCES ref.region(id),
  industry_id    smallint REFERENCES ref.industry(id),
  founded_on     date,
  staff_count    integer CHECK (staff_count >= 0),
  annual_revenue ref.money,
  export_share_pct ref.share_pct,
  export_markets text[],
  has_interest_loans boolean,
  halal_activity_note text,
  profile_completeness_pct smallint NOT NULL DEFAULT 0 CHECK (profile_completeness_pct BETWEEN 0 AND 100),
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  deleted_at     timestamptz,
  UNIQUE (user_id, kind)
);
COMMENT ON TABLE crm.client IS 'Профиль клиента платформы: бизнес, ИП, физлицо или инвестор';
CREATE INDEX ON crm.client (region_id, industry_id) WHERE deleted_at IS NULL;

-- Анкета бизнеса (шаг 2 регистрации) — версионируемая
CREATE TABLE crm.questionnaire (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  client_id      uuid NOT NULL REFERENCES crm.client(id) ON DELETE CASCADE,
  version_no     integer NOT NULL DEFAULT 1,
  is_current     boolean NOT NULL DEFAULT true,
  requested_amount ref.money,
  currency_code  char(3) REFERENCES ref.currency(code),
  requested_term_months smallint,
  purpose_id     smallint REFERENCES ref.purpose(id),
  purpose_note   text,
  preferred_contract_types smallint[] NOT NULL DEFAULT '{}',
  collateral_note text,
  monthly_turnover ref.money,
  answers        jsonb NOT NULL DEFAULT '{}'::jsonb,
  screening      jsonb NOT NULL DEFAULT '{}'::jsonb,       -- халяльный скрининг: алкоголь/табак/азартные игры/процентный доход
  completed_at   timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now(),
  UNIQUE (client_id, version_no)
);
CREATE UNIQUE INDEX questionnaire_one_current ON crm.questionnaire (client_id) WHERE is_current;

-- Результат подбора: снимок ранжирования предложений под анкету
CREATE TABLE crm.match_run (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  questionnaire_id uuid NOT NULL REFERENCES crm.questionnaire(id) ON DELETE CASCADE,
  algorithm_version text NOT NULL DEFAULT 'v1',
  criteria         jsonb NOT NULL DEFAULT '{}'::jsonb,
  result_count     integer NOT NULL DEFAULT 0,
  created_at       timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE crm.match_result (
  match_run_id uuid NOT NULL REFERENCES crm.match_run(id) ON DELETE CASCADE,
  product_id   uuid NOT NULL REFERENCES catalog.product(id) ON DELETE CASCADE,
  rank         smallint NOT NULL,
  score        numeric(6,3) NOT NULL,
  reasons      jsonb NOT NULL DEFAULT '[]'::jsonb,
  PRIMARY KEY (match_run_id, product_id),
  UNIQUE (match_run_id, rank)
);

-- Заявка клиента в организацию (лид)
CREATE TABLE crm.lead (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  public_code      text NOT NULL UNIQUE,
  client_id        uuid NOT NULL REFERENCES crm.client(id) ON DELETE CASCADE,
  organization_id  uuid NOT NULL REFERENCES org.organization(id) ON DELETE CASCADE,
  product_id       uuid REFERENCES catalog.product(id) ON DELETE SET NULL,
  offer_version_id uuid REFERENCES catalog.offer_version(id) ON DELETE SET NULL,
  questionnaire_id uuid REFERENCES crm.questionnaire(id),
  status           ref.lead_status NOT NULL DEFAULT 'new',
  requested_amount ref.money,
  currency_code    char(3) REFERENCES ref.currency(code),
  requested_term_months smallint,
  is_anonymized    boolean NOT NULL DEFAULT true,          -- банк видит обезличенную анкету до принятия
  assigned_user_id uuid REFERENCES iam.app_user(id),
  consent_id       uuid,
  decision_note    text,
  approved_amount  ref.money,
  approved_margin_pct ref.rate_pct,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  first_response_at timestamptz,
  closed_at        timestamptz
);
COMMENT ON TABLE crm.lead IS 'Заявка клиента по предложению; SLA первичного ответа контролируется платформой';
CREATE INDEX ON crm.lead (organization_id, status, created_at DESC);
CREATE INDEX ON crm.lead (client_id, created_at DESC);

CREATE TABLE crm.lead_event (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lead_id     uuid NOT NULL REFERENCES crm.lead(id) ON DELETE CASCADE,
  actor_id    uuid REFERENCES iam.app_user(id),
  from_status ref.lead_status,
  to_status   ref.lead_status NOT NULL,
  comment     text,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON crm.lead_event (lead_id, created_at);

CREATE TABLE crm.lead_message (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lead_id    uuid NOT NULL REFERENCES crm.lead(id) ON DELETE CASCADE,
  sender_id  uuid NOT NULL REFERENCES iam.app_user(id),
  body       text NOT NULL,
  attachments jsonb NOT NULL DEFAULT '[]'::jsonb,
  read_at    timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON crm.lead_message (lead_id, created_at);

CREATE TABLE crm.consent (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid NOT NULL REFERENCES iam.app_user(id) ON DELETE CASCADE,
  purpose     text NOT NULL,                                -- 'personal_data','share_with_org','marketing'
  organization_id uuid REFERENCES org.organization(id),
  document_version text NOT NULL,
  granted_at  timestamptz NOT NULL DEFAULT now(),
  revoked_at  timestamptz,
  ip          inet
);
COMMENT ON TABLE crm.consent IS 'Согласия на обработку и передачу персональных данных (закон РУз «О персональных данных»)';
ALTER TABLE crm.lead ADD CONSTRAINT lead_consent_fk FOREIGN KEY (consent_id) REFERENCES crm.consent(id);

-- Избранное, сравнение, сохранённые поиски
CREATE TABLE crm.favorite (
  user_id    uuid NOT NULL REFERENCES iam.app_user(id) ON DELETE CASCADE,
  product_id uuid NOT NULL REFERENCES catalog.product(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, product_id)
);

CREATE TABLE crm.comparison (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid REFERENCES iam.app_user(id) ON DELETE CASCADE,
  anon_key   text,
  title      text,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT comparison_owner CHECK (user_id IS NOT NULL OR anon_key IS NOT NULL)
);

CREATE TABLE crm.comparison_item (
  comparison_id uuid NOT NULL REFERENCES crm.comparison(id) ON DELETE CASCADE,
  product_id    uuid NOT NULL REFERENCES catalog.product(id) ON DELETE CASCADE,
  position      smallint NOT NULL CHECK (position BETWEEN 1 AND 4),
  PRIMARY KEY (comparison_id, product_id),
  UNIQUE (comparison_id, position)
);

CREATE TABLE crm.saved_search (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL REFERENCES iam.app_user(id) ON DELETE CASCADE,
  name       text NOT NULL,
  filters    jsonb NOT NULL,
  alert_channel ref.notify_channel,
  alert_enabled boolean NOT NULL DEFAULT false,
  last_alert_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE crm.review (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  author_user_id  uuid NOT NULL REFERENCES iam.app_user(id) ON DELETE CASCADE,
  organization_id uuid NOT NULL REFERENCES org.organization(id) ON DELETE CASCADE,
  product_id      uuid REFERENCES catalog.product(id) ON DELETE SET NULL,
  rating          smallint NOT NULL CHECK (rating BETWEEN 1 AND 5),
  body            text,
  status          ref.moderation_status NOT NULL DEFAULT 'submitted',
  created_at      timestamptz NOT NULL DEFAULT now(),
  UNIQUE (author_user_id, organization_id, product_id)
);

-- =====================================================================================
-- 10. РЫНОЧНЫЕ ДАННЫЕ (schema market)
-- =====================================================================================
CREATE TABLE market.rate_observation (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id  uuid NOT NULL REFERENCES org.organization(id) ON DELETE CASCADE,
  contract_type_id smallint NOT NULL REFERENCES ref.contract_type(id),
  segment_id       smallint REFERENCES ref.client_segment(id),
  currency_code    char(3) NOT NULL REFERENCES ref.currency(code),
  observed_on      date NOT NULL,
  margin_min_pct   ref.rate_pct,
  margin_max_pct   ref.rate_pct,
  benchmark        ref.benchmark_code NOT NULL DEFAULT 'none',
  benchmark_spread ref.rate_pct,
  is_negotiable    boolean NOT NULL DEFAULT false,
  source_id        uuid,
  confidence       smallint NOT NULL DEFAULT 3 CHECK (confidence BETWEEN 1 AND 5),
  created_at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT rate_margin_order CHECK (margin_max_pct IS NULL OR margin_min_pct IS NULL OR margin_max_pct >= margin_min_pct)
);
-- уникальность с необязательным сегментом — через выражение coalesce
CREATE UNIQUE INDEX rate_observation_uq ON market.rate_observation
  (organization_id, contract_type_id, coalesce(segment_id, 0), observed_on, currency_code);
CREATE INDEX ON market.rate_observation (observed_on DESC, contract_type_id);
COMMENT ON TABLE market.rate_observation IS 'Точечные наблюдения ставок/наценок — основа графиков «Ставки и аналитика»';

CREATE TABLE market.metric (
  id          smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  code        ref.slug NOT NULL UNIQUE,                   -- portfolio-volume, avg-margin, active-offers
  name_i18n   jsonb NOT NULL,
  unit        text NOT NULL,
  higher_is_better boolean
);

CREATE TABLE market.metric_value (
  metric_id       smallint NOT NULL REFERENCES market.metric(id) ON DELETE CASCADE,
  period_start    date NOT NULL,
  period_type     text NOT NULL CHECK (period_type IN ('day','month','quarter','year')),
  organization_id uuid REFERENCES org.organization(id) ON DELETE CASCADE,
  contract_type_id smallint REFERENCES ref.contract_type(id),
  region_id       smallint REFERENCES ref.region(id),
  value           numeric(20,4) NOT NULL,
  currency_code   char(3) REFERENCES ref.currency(code),
  source_id       uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid()
);
CREATE UNIQUE INDEX metric_value_uq ON market.metric_value
  (metric_id, period_type, period_start,
   coalesce(organization_id,'00000000-0000-0000-0000-000000000000'::uuid),
   coalesce(contract_type_id, 0), coalesce(region_id, 0));
CREATE INDEX ON market.metric_value (period_start DESC, metric_id);

CREATE TABLE market.portfolio_snapshot (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id  uuid NOT NULL REFERENCES org.organization(id) ON DELETE CASCADE,
  as_of            date NOT NULL,
  contract_type_id smallint REFERENCES ref.contract_type(id),
  portfolio_amount ref.money NOT NULL,
  currency_code    char(3) NOT NULL REFERENCES ref.currency(code),
  clients_count    integer CHECK (clients_count >= 0),
  npf_pct          ref.share_pct,                          -- доля проблемного финансирования
  source_id        uuid
);
CREATE UNIQUE INDEX portfolio_snapshot_uq ON market.portfolio_snapshot
  (organization_id, as_of, coalesce(contract_type_id, 0));

-- =====================================================================================
-- 11. РЕГУЛЯТОРИКА И ШАРИАТСКИЕ СТАНДАРТЫ (schema regulatory)
-- =====================================================================================
CREATE TABLE regulatory.document (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  kind            ref.doc_kind NOT NULL,
  code            text,                                    -- «ЗРУ-993», «AAOIFI SS 8»
  title_i18n      jsonb NOT NULL,
  issuer          text NOT NULL,                           -- Олий Мажлис, ЦБ РУз, AAOIFI, IFSB
  issued_on       date,
  effective_from  date,
  effective_to    date,
  status          ref.entity_status NOT NULL DEFAULT 'active',
  summary_i18n    jsonb,
  body_url        ref.url,
  file_id         uuid,
  language        ref.locale_code NOT NULL DEFAULT 'ru',
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  search_tsv      tsvector GENERATED ALWAYS AS (
                    to_tsvector('simple', coalesce(code,'') || ' ' || coalesce(title_i18n ->> 'ru','') || ' ' || coalesce(summary_i18n ->> 'ru',''))
                  ) STORED,
  UNIQUE (kind, code, issuer)
);
CREATE INDEX ON regulatory.document USING gin (search_tsv);
CREATE INDEX ON regulatory.document (kind, issued_on DESC);

CREATE TABLE regulatory.document_version (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  document_id uuid NOT NULL REFERENCES regulatory.document(id) ON DELETE CASCADE,
  version_no  integer NOT NULL,
  changed_on  date NOT NULL,
  change_note text,
  file_id     uuid,
  UNIQUE (document_id, version_no)
);

-- Привязка нормативного/шариатского документа к продукту или организации
CREATE TABLE regulatory.document_link (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  document_id   uuid NOT NULL REFERENCES regulatory.document(id) ON DELETE CASCADE,
  entity_type   text NOT NULL CHECK (entity_type IN ('organization','product','offer_version','contract_type')),
  entity_id     uuid,
  entity_int_id smallint,
  relation      text NOT NULL DEFAULT 'governed_by',
  note          text,
  CONSTRAINT doc_link_target CHECK (
    (entity_type = 'contract_type' AND entity_int_id IS NOT NULL AND entity_id IS NULL)
    OR (entity_type <> 'contract_type' AND entity_id IS NOT NULL)
  )
);
CREATE INDEX ON regulatory.document_link (entity_type, entity_id);

CREATE TABLE regulatory.shariah_opinion (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id  uuid REFERENCES org.organization(id) ON DELETE CASCADE,
  offer_version_id uuid REFERENCES catalog.offer_version(id) ON DELETE CASCADE,
  board_id         uuid REFERENCES org.shariah_board(id),
  doc_no           text NOT NULL,
  issued_on        date NOT NULL,
  valid_until      date,
  verdict          ref.shariah_verdict NOT NULL,
  conditions_i18n  jsonb,
  signed_by        uuid REFERENCES org.shariah_scholar(id),
  file_id          uuid,
  created_at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT opinion_target CHECK (organization_id IS NOT NULL OR offer_version_id IS NOT NULL),
  CONSTRAINT opinion_period CHECK (valid_until IS NULL OR valid_until >= issued_on)
);
CREATE INDEX ON regulatory.shariah_opinion (valid_until) WHERE valid_until IS NOT NULL;

-- Чек-лист шариатского аудита (AAOIFI) по продукту
CREATE TABLE regulatory.compliance_check (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  offer_version_id uuid NOT NULL REFERENCES catalog.offer_version(id) ON DELETE CASCADE,
  standard_id      uuid REFERENCES regulatory.document(id),
  criterion_code   text NOT NULL,                          -- riba, gharar, maysir, asset_backing, ownership_transfer
  result           text NOT NULL CHECK (result IN ('pass','fail','n_a','needs_review')),
  finding          text,
  severity         smallint CHECK (severity BETWEEN 1 AND 5),
  checked_by       uuid REFERENCES iam.app_user(id),
  checked_at       timestamptz NOT NULL DEFAULT now(),
  UNIQUE (offer_version_id, criterion_code, standard_id)
);
COMMENT ON TABLE regulatory.compliance_check IS 'Результаты шариатской экспертизы по критериям (риба, гарар, мейсир, обеспеченность активом)';

-- =====================================================================================
-- 12. КОНТЕНТ: ОБРАЗОВАНИЕ, БИБЛИОТЕКА, ВАКАНСИИ, НОВОСТИ (schema content)
-- =====================================================================================
CREATE TABLE content.provider (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid REFERENCES org.organization(id) ON DELETE SET NULL,
  name            text NOT NULL,
  kind            text NOT NULL CHECK (kind IN ('university','academy','association','company','individual')),
  website         ref.url,
  is_verified     boolean NOT NULL DEFAULT false
);

CREATE TABLE content.course (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  provider_id   uuid REFERENCES content.provider(id) ON DELETE SET NULL,
  slug          ref.slug NOT NULL UNIQUE,
  title_i18n    jsonb NOT NULL,
  summary_i18n  jsonb,
  level         text NOT NULL CHECK (level IN ('basic','advanced','certification')),
  format        text NOT NULL CHECK (format IN ('online','offline','hybrid','self_paced')),
  language      ref.locale_code NOT NULL DEFAULT 'ru',
  duration_hours numeric(6,1),
  price         ref.money NOT NULL DEFAULT 0,
  currency_code char(3) REFERENCES ref.currency(code),
  certificate   text,                                      -- CIPA, CSAA, внутренний сертификат
  cover_file_id uuid,
  status        ref.entity_status NOT NULL DEFAULT 'draft',
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON content.course (level, status);

CREATE TABLE content.course_session (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  course_id   uuid NOT NULL REFERENCES content.course(id) ON DELETE CASCADE,
  starts_at   timestamptz NOT NULL,
  ends_at     timestamptz,
  location    text,
  seats_total integer CHECK (seats_total > 0),
  seats_taken integer NOT NULL DEFAULT 0 CHECK (seats_taken >= 0),
  registration_url ref.url,
  status      ref.entity_status NOT NULL DEFAULT 'active',
  CONSTRAINT session_period CHECK (ends_at IS NULL OR ends_at > starts_at),
  CONSTRAINT session_seats  CHECK (seats_total IS NULL OR seats_taken <= seats_total)
);
CREATE INDEX ON content.course_session (starts_at);

CREATE TABLE content.enrollment (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  session_id uuid NOT NULL REFERENCES content.course_session(id) ON DELETE CASCADE,
  user_id    uuid NOT NULL REFERENCES iam.app_user(id) ON DELETE CASCADE,
  status     text NOT NULL DEFAULT 'registered' CHECK (status IN ('registered','attended','completed','cancelled','no_show')),
  completed_at timestamptz,
  certificate_file_id uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (session_id, user_id)
);

CREATE TABLE content.library_item (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  kind          ref.content_kind NOT NULL,
  slug          ref.slug NOT NULL UNIQUE,
  title_i18n    jsonb NOT NULL,
  authors       text[],
  publisher     text,
  published_year smallint CHECK (published_year BETWEEN 1900 AND 2200),
  language      ref.locale_code NOT NULL DEFAULT 'ru',
  isbn          text,
  abstract_i18n jsonb,
  file_id       uuid,
  external_url  ref.url,
  cover_file_id uuid,
  access_level  text NOT NULL DEFAULT 'public' CHECK (access_level IN ('public','registered','members_only')),
  downloads_count integer NOT NULL DEFAULT 0,
  status        ref.entity_status NOT NULL DEFAULT 'draft',
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  search_tsv    tsvector GENERATED ALWAYS AS (
                  to_tsvector('simple', coalesce(title_i18n ->> 'ru','') || ' ' || coalesce(array_to_string(authors,' '),''))
                ) STORED
);
CREATE INDEX ON content.library_item USING gin (search_tsv);
CREATE INDEX ON content.library_item (kind, status);

CREATE TABLE content.library_item_tag (
  library_item_id uuid    NOT NULL REFERENCES content.library_item(id) ON DELETE CASCADE,
  tag_id          integer NOT NULL REFERENCES ref.tag(id) ON DELETE CASCADE,
  PRIMARY KEY (library_item_id, tag_id)
);

CREATE TABLE content.job (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES org.organization(id) ON DELETE CASCADE,
  title           text NOT NULL,
  job_kind        ref.job_kind NOT NULL DEFAULT 'full_time',
  region_id       smallint REFERENCES ref.region(id),
  category        text,                                    -- islamic_window, takaful, consulting, internship
  salary_min      ref.money,
  salary_max      ref.money,
  currency_code   char(3) REFERENCES ref.currency(code),
  description_i18n jsonb,
  requirements_i18n jsonb,
  contact_email   ref.email,
  apply_url       ref.url,
  published_at    timestamptz,
  expires_at      timestamptz,
  status          ref.moderation_status NOT NULL DEFAULT 'draft',
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT salary_order CHECK (salary_max IS NULL OR salary_min IS NULL OR salary_max >= salary_min)
);
CREATE INDEX ON content.job (status, published_at DESC);
CREATE INDEX ON content.job (organization_id);

CREATE TABLE content.job_application (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  job_id      uuid NOT NULL REFERENCES content.job(id) ON DELETE CASCADE,
  user_id     uuid REFERENCES iam.app_user(id) ON DELETE SET NULL,
  full_name   text NOT NULL,
  email       ref.email NOT NULL,
  phone       ref.phone_e164,
  cv_file_id  uuid,
  cover_letter text,
  status      text NOT NULL DEFAULT 'new' CHECK (status IN ('new','reviewed','invited','rejected','hired')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (job_id, email)
);

CREATE TABLE content.article (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  slug          ref.slug NOT NULL UNIQUE,
  kind          text NOT NULL DEFAULT 'news' CHECK (kind IN ('news','analysis','interview','press_release','case_study')),
  title_i18n    jsonb NOT NULL,
  lead_i18n     jsonb,
  body_i18n     jsonb,
  cover_file_id uuid,
  author_user_id uuid REFERENCES iam.app_user(id),
  organization_id uuid REFERENCES org.organization(id) ON DELETE SET NULL,
  document_id   uuid REFERENCES regulatory.document(id) ON DELETE SET NULL,
  published_at  timestamptz,
  status        ref.moderation_status NOT NULL DEFAULT 'draft',
  views_count   integer NOT NULL DEFAULT 0,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  search_tsv    tsvector GENERATED ALWAYS AS (
                  to_tsvector('simple', coalesce(title_i18n ->> 'ru','') || ' ' || coalesce(lead_i18n ->> 'ru',''))
                ) STORED
);
CREATE INDEX ON content.article USING gin (search_tsv);
CREATE INDEX ON content.article (status, published_at DESC);

-- Экосистема: консалтинг, аудит, поставщики услуг
CREATE TABLE content.service_offering (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES org.organization(id) ON DELETE CASCADE,
  name_i18n       jsonb NOT NULL,
  category        text NOT NULL CHECK (category IN ('shariah_audit','consulting','training','it','legal','rating','takaful_broker')),
  description_i18n jsonb,
  price_from      ref.money,
  currency_code   char(3) REFERENCES ref.currency(code),
  status          ref.entity_status NOT NULL DEFAULT 'active'
);

-- =====================================================================================
-- 13. ОПЕРАЦИОННЫЙ СЛОЙ (schema ops)
-- =====================================================================================
CREATE TABLE ops.file (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  storage_key   text NOT NULL UNIQUE,
  bucket        text NOT NULL DEFAULT 'raqam-prod',
  original_name text NOT NULL,
  mime_type     text NOT NULL,
  size_bytes    bigint NOT NULL CHECK (size_bytes >= 0),
  checksum_sha256 text,
  uploaded_by   uuid REFERENCES iam.app_user(id),
  is_public     boolean NOT NULL DEFAULT false,
  virus_scan_status text NOT NULL DEFAULT 'pending' CHECK (virus_scan_status IN ('pending','clean','infected','failed')),
  created_at    timestamptz NOT NULL DEFAULT now(),
  deleted_at    timestamptz
);

-- Отложенные FK на файлы
ALTER TABLE iam.app_user        ADD CONSTRAINT user_avatar_fk    FOREIGN KEY (avatar_file_id)   REFERENCES ops.file(id) ON DELETE SET NULL;
ALTER TABLE org.organization    ADD CONSTRAINT org_logo_fk       FOREIGN KEY (logo_file_id)     REFERENCES ops.file(id) ON DELETE SET NULL;
ALTER TABLE org.organization_license ADD CONSTRAINT license_file_fk FOREIGN KEY (document_file_id) REFERENCES ops.file(id) ON DELETE SET NULL;
ALTER TABLE org.shariah_board   ADD CONSTRAINT board_charter_fk  FOREIGN KEY (charter_file_id)  REFERENCES ops.file(id) ON DELETE SET NULL;
ALTER TABLE org.shariah_scholar ADD CONSTRAINT scholar_photo_fk  FOREIGN KEY (photo_file_id)    REFERENCES ops.file(id) ON DELETE SET NULL;
ALTER TABLE regulatory.document ADD CONSTRAINT doc_file_fk       FOREIGN KEY (file_id)          REFERENCES ops.file(id) ON DELETE SET NULL;
ALTER TABLE regulatory.document_version ADD CONSTRAINT doc_ver_file_fk FOREIGN KEY (file_id)    REFERENCES ops.file(id) ON DELETE SET NULL;
ALTER TABLE regulatory.shariah_opinion  ADD CONSTRAINT opinion_file_fk FOREIGN KEY (file_id)    REFERENCES ops.file(id) ON DELETE SET NULL;
ALTER TABLE content.course      ADD CONSTRAINT course_cover_fk   FOREIGN KEY (cover_file_id)    REFERENCES ops.file(id) ON DELETE SET NULL;
ALTER TABLE content.enrollment  ADD CONSTRAINT enroll_cert_fk    FOREIGN KEY (certificate_file_id) REFERENCES ops.file(id) ON DELETE SET NULL;
ALTER TABLE content.library_item ADD CONSTRAINT lib_file_fk      FOREIGN KEY (file_id)          REFERENCES ops.file(id) ON DELETE SET NULL;
ALTER TABLE content.library_item ADD CONSTRAINT lib_cover_fk     FOREIGN KEY (cover_file_id)    REFERENCES ops.file(id) ON DELETE SET NULL;
ALTER TABLE content.job_application ADD CONSTRAINT cv_file_fk    FOREIGN KEY (cv_file_id)       REFERENCES ops.file(id) ON DELETE SET NULL;
ALTER TABLE content.article     ADD CONSTRAINT article_cover_fk  FOREIGN KEY (cover_file_id)    REFERENCES ops.file(id) ON DELETE SET NULL;

CREATE TABLE ops.data_source (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code         ref.slug NOT NULL UNIQUE,                   -- cbu-open-data, bank-website, partner-api, manual
  name_i18n    jsonb NOT NULL,
  kind         text NOT NULL CHECK (kind IN ('api','scraper','file_upload','manual','partner_feed')),
  url          ref.url,
  organization_id uuid REFERENCES org.organization(id) ON DELETE SET NULL,
  reliability  smallint NOT NULL DEFAULT 3 CHECK (reliability BETWEEN 1 AND 5),
  schedule_cron text,
  is_active    boolean NOT NULL DEFAULT true
);
ALTER TABLE market.rate_observation   ADD CONSTRAINT rate_source_fk FOREIGN KEY (source_id) REFERENCES ops.data_source(id);
ALTER TABLE market.metric_value       ADD CONSTRAINT metric_source_fk FOREIGN KEY (source_id) REFERENCES ops.data_source(id);
ALTER TABLE market.portfolio_snapshot ADD CONSTRAINT portfolio_source_fk FOREIGN KEY (source_id) REFERENCES ops.data_source(id);

CREATE TABLE ops.ingestion_run (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  data_source_id uuid NOT NULL REFERENCES ops.data_source(id) ON DELETE CASCADE,
  started_at     timestamptz NOT NULL DEFAULT now(),
  finished_at    timestamptz,
  status         text NOT NULL DEFAULT 'running' CHECK (status IN ('running','success','partial','failed')),
  rows_read      integer NOT NULL DEFAULT 0,
  rows_written   integer NOT NULL DEFAULT 0,
  error_text     text,
  log            jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE INDEX ON ops.ingestion_run (data_source_id, started_at DESC);

CREATE TABLE ops.notification (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid REFERENCES iam.app_user(id) ON DELETE CASCADE,
  organization_id uuid REFERENCES org.organization(id) ON DELETE CASCADE,
  channel     ref.notify_channel NOT NULL,
  template_code text NOT NULL,
  payload     jsonb NOT NULL DEFAULT '{}'::jsonb,
  subject     text,
  body        text,
  status      text NOT NULL DEFAULT 'queued' CHECK (status IN ('queued','sent','delivered','failed','read')),
  scheduled_at timestamptz NOT NULL DEFAULT now(),
  sent_at     timestamptz,
  read_at     timestamptz,
  error_text  text,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON ops.notification (status, scheduled_at) WHERE status = 'queued';
CREATE INDEX ON ops.notification (user_id, created_at DESC);

-- Transactional outbox для интеграций и событийной шины
CREATE TABLE ops.outbox_event (
  id             bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  aggregate_type text NOT NULL,
  aggregate_id   uuid NOT NULL,
  event_type     text NOT NULL,
  payload        jsonb NOT NULL,
  created_at     timestamptz NOT NULL DEFAULT now(),
  published_at   timestamptz,
  attempts       smallint NOT NULL DEFAULT 0
);
CREATE INDEX ON ops.outbox_event (created_at) WHERE published_at IS NULL;

CREATE TABLE ops.feature_flag (
  code        ref.slug PRIMARY KEY,
  description text,
  is_enabled  boolean NOT NULL DEFAULT false,
  rollout_pct smallint NOT NULL DEFAULT 0 CHECK (rollout_pct BETWEEN 0 AND 100),
  updated_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE ops.translation (
  key       text NOT NULL,
  locale    ref.locale_code NOT NULL,
  value     text NOT NULL,
  namespace text NOT NULL DEFAULT 'app',
  PRIMARY KEY (namespace, key, locale)
);

-- =====================================================================================
-- 14. АУДИТ (schema audit)
-- =====================================================================================
CREATE TABLE audit.change_log (
  id          bigint GENERATED ALWAYS AS IDENTITY,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  schema_name text NOT NULL,
  table_name  text NOT NULL,
  row_id      uuid,
  action      ref.audit_action NOT NULL,
  actor_id    uuid,
  old_data    jsonb,
  new_data    jsonb,
  PRIMARY KEY (id, occurred_at)
) PARTITION BY RANGE (occurred_at);

CREATE TABLE audit.change_log_default PARTITION OF audit.change_log DEFAULT;
CREATE TABLE audit.change_log_2026_08 PARTITION OF audit.change_log
  FOR VALUES FROM ('2026-08-01+00') TO ('2026-09-01+00');
CREATE TABLE audit.change_log_2026_09 PARTITION OF audit.change_log
  FOR VALUES FROM ('2026-09-01+00') TO ('2026-10-01+00');
CREATE INDEX ON audit.change_log (schema_name, table_name, row_id, occurred_at DESC);
CREATE INDEX ON audit.change_log (actor_id, occurred_at DESC);

CREATE TABLE audit.access_log (
  id          bigint GENERATED ALWAYS AS IDENTITY,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  user_id     uuid,
  action      ref.audit_action NOT NULL,
  object_type text,
  object_id   uuid,
  ip          inet,
  user_agent  text,
  detail      jsonb NOT NULL DEFAULT '{}'::jsonb,
  PRIMARY KEY (id, occurred_at)
) PARTITION BY RANGE (occurred_at);
CREATE TABLE audit.access_log_default PARTITION OF audit.access_log DEFAULT;
CREATE INDEX ON audit.access_log (user_id, occurred_at DESC);

-- =====================================================================================
-- 15. АНАЛИТИКА СОБЫТИЙ (schema analytics)
-- =====================================================================================
CREATE TABLE analytics.event (
  id           bigint GENERATED ALWAYS AS IDENTITY,
  occurred_at  timestamptz NOT NULL DEFAULT now(),
  event_type   text NOT NULL,                               -- offer_view, offer_compare, lead_submit, search
  user_id      uuid,
  session_key  text,
  organization_id uuid,
  product_id   uuid,
  properties   jsonb NOT NULL DEFAULT '{}'::jsonb,
  utm          jsonb,
  ip_hash      text,
  PRIMARY KEY (id, occurred_at)
) PARTITION BY RANGE (occurred_at);

CREATE TABLE analytics.event_default PARTITION OF analytics.event DEFAULT;
CREATE TABLE analytics.event_2026_08 PARTITION OF analytics.event
  FOR VALUES FROM ('2026-08-01+00') TO ('2026-09-01+00');
CREATE TABLE analytics.event_2026_09 PARTITION OF analytics.event
  FOR VALUES FROM ('2026-09-01+00') TO ('2026-10-01+00');
CREATE INDEX ON analytics.event (event_type, occurred_at DESC);
CREATE INDEX ON analytics.event (product_id, occurred_at DESC);
CREATE INDEX ON analytics.event USING gin (properties jsonb_path_ops);

CREATE TABLE analytics.search_query_log (
  id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  user_id     uuid,
  query_text  text,
  filters     jsonb NOT NULL DEFAULT '{}'::jsonb,
  result_count integer NOT NULL DEFAULT 0,
  clicked_product_id uuid
);
CREATE INDEX ON analytics.search_query_log (occurred_at DESC);

-- =====================================================================================
-- 16. ТРИГГЕРЫ updated_at
-- =====================================================================================
DO $$
DECLARE t record;
BEGIN
  FOR t IN
    SELECT c.oid::regclass AS tbl
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'updated_at' AND a.attnum > 0 AND NOT a.attisdropped
    WHERE c.relkind = 'r'
      AND n.nspname IN ('ref','iam','org','catalog','crm','market','regulatory','content','ops')
  LOOP
    EXECUTE format('CREATE TRIGGER trg_set_updated_at BEFORE UPDATE ON %s FOR EACH ROW EXECUTE FUNCTION ops.set_updated_at()', t.tbl);
  END LOOP;
END
$$;

-- Аудит на критичных таблицах
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'org.organization','org.partner_application','catalog.product','catalog.offer_version',
    'catalog.moderation_case','crm.lead','crm.client','regulatory.shariah_opinion','iam.user_role'
  ]
  LOOP
    EXECUTE format('CREATE TRIGGER trg_audit AFTER INSERT OR UPDATE OR DELETE ON %s FOR EACH ROW EXECUTE FUNCTION audit.log_change()', t);
  END LOOP;
END
$$;

-- =====================================================================================
-- 17. БИЗНЕС-ЛОГИКА: ПУБЛИКАЦИЯ ВЕРСИИ ПРЕДЛОЖЕНИЯ
-- =====================================================================================
CREATE OR REPLACE FUNCTION catalog.publish_offer_version(p_version_id uuid, p_actor uuid DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v record;
BEGIN
  SELECT ov.*, p.organization_id, p.name_i18n
    INTO v
  FROM catalog.offer_version ov
  JOIN catalog.product p ON p.id = ov.product_id
  WHERE ov.id = p_version_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'offer_version % not found', p_version_id USING ERRCODE = 'no_data_found';
  END IF;
  IF v.status <> 'approved' THEN
    RAISE EXCEPTION 'Версия % не одобрена модератором (статус %)', p_version_id, v.status USING ERRCODE = 'check_violation';
  END IF;
  IF v.shariah_verdict = 'non_compliant' THEN
    RAISE EXCEPTION 'Публикация запрещена: отрицательное шариатское заключение' USING ERRCODE = 'check_violation';
  END IF;

  UPDATE catalog.offer_version SET status = 'withdrawn'
   WHERE product_id = v.product_id AND status = 'published' AND id <> p_version_id;

  UPDATE catalog.offer_version
     SET status = 'published', published_at = coalesce(published_at, now())
   WHERE id = p_version_id;

  INSERT INTO catalog.offer AS o (
    product_id, offer_version_id, organization_id, contract_type_id, display_name,
    margin_min_pct, margin_max_pct, amount_min, amount_max, currency_code,
    term_min_months, term_max_months, shariah_verdict, published_at)
  SELECT v.product_id, p_version_id, v.organization_id, ov.contract_type_id,
         coalesce(v.name_i18n ->> 'ru', v.name_i18n ->> 'uz', 'Без названия'),
         ov.margin_min_pct, ov.margin_max_pct, ov.amount_min, ov.amount_max, ov.currency_code,
         ov.term_min_months, ov.term_max_months, ov.shariah_verdict, now()
  FROM catalog.offer_version ov
  WHERE ov.id = p_version_id
  ON CONFLICT (product_id) DO UPDATE SET
    offer_version_id = EXCLUDED.offer_version_id,
    contract_type_id = EXCLUDED.contract_type_id,
    display_name     = EXCLUDED.display_name,
    margin_min_pct   = EXCLUDED.margin_min_pct,
    margin_max_pct   = EXCLUDED.margin_max_pct,
    amount_min       = EXCLUDED.amount_min,
    amount_max       = EXCLUDED.amount_max,
    currency_code    = EXCLUDED.currency_code,
    term_min_months  = EXCLUDED.term_min_months,
    term_max_months  = EXCLUDED.term_max_months,
    shariah_verdict  = EXCLUDED.shariah_verdict,
    published_at     = EXCLUDED.published_at,
    updated_at       = now();

  INSERT INTO ops.outbox_event (aggregate_type, aggregate_id, event_type, payload)
  VALUES ('offer', v.product_id, 'offer.published',
          jsonb_build_object('product_id', v.product_id, 'version_id', p_version_id, 'actor', p_actor));
END;
$$;

-- Автозакрытие просроченных шариатских заключений
CREATE OR REPLACE FUNCTION catalog.expire_stale_offers() RETURNS integer
LANGUAGE sql AS $$
  WITH x AS (
    UPDATE catalog.offer_version
       SET status = 'expired'
     WHERE status = 'published'
       AND shariah_valid_until IS NOT NULL
       AND shariah_valid_until < current_date
    RETURNING product_id
  ), d AS (
    DELETE FROM catalog.offer o USING x WHERE o.product_id = x.product_id RETURNING 1
  )
  SELECT count(*)::integer FROM d;
$$;

-- =====================================================================================
-- 18. ПРЕДСТАВЛЕНИЯ И ВИТРИНЫ
-- =====================================================================================
CREATE OR REPLACE VIEW catalog.v_marketplace_offer AS
SELECT
  o.product_id,
  p.public_code,
  o.display_name,
  ct.code                       AS contract_code,
  ct.name_i18n                  AS contract_name_i18n,
  fi.short_name              AS organization_name,
  fi.initials,
  fi.kind                    AS organization_kind,
  o.margin_min_pct,
  o.margin_max_pct,
  o.amount_min,
  o.amount_max,
  o.currency_code,
  o.term_min_months,
  o.term_max_months,
  o.shariah_verdict,
  ov.decision_sla_days,
  ov.takaful_required,
  o.published_at,
  o.popularity_score
FROM catalog.offer o
JOIN catalog.product p       ON p.id = o.product_id
JOIN catalog.offer_version ov ON ov.id = o.offer_version_id
JOIN ref.contract_type ct    ON ct.id = o.contract_type_id
JOIN org.organization fi  ON fi.id = o.organization_id
WHERE fi.status = 'active' AND fi.deleted_at IS NULL;

COMMENT ON VIEW catalog.v_marketplace_offer IS 'Плоское представление витрины маркетплейса для API-выдачи и сравнения';

-- Матрица покрытия: какие типы контрактов есть у каждой организации
CREATE MATERIALIZED VIEW analytics.mv_coverage_matrix AS
SELECT
  fi.id                      AS organization_id,
  fi.short_name,
  ct.id                         AS contract_type_id,
  ct.code                       AS contract_code,
  count(o.product_id)           AS offers_count,
  min(o.margin_min_pct)         AS best_margin_pct
FROM org.organization fi
CROSS JOIN ref.contract_type ct
LEFT JOIN catalog.offer o ON o.organization_id = fi.id AND o.contract_type_id = ct.id
WHERE fi.status = 'active'
GROUP BY fi.id, fi.short_name, ct.id, ct.code;
CREATE UNIQUE INDEX ON analytics.mv_coverage_matrix (organization_id, contract_type_id);

-- Ежемесячная динамика ставок по типам контрактов
CREATE MATERIALIZED VIEW analytics.mv_rate_trend_monthly AS
SELECT
  date_trunc('month', observed_on)::date AS period_start,
  contract_type_id,
  currency_code,
  round(avg((coalesce(margin_min_pct, margin_max_pct) + coalesce(margin_max_pct, margin_min_pct)) / 2.0), 2) AS avg_margin_pct,
  min(margin_min_pct)  AS min_margin_pct,
  max(margin_max_pct)  AS max_margin_pct,
  count(*)             AS observations
FROM market.rate_observation
GROUP BY 1, 2, 3;
CREATE UNIQUE INDEX ON analytics.mv_rate_trend_monthly (period_start, contract_type_id, currency_code);

-- Воронка лидов по организациям
CREATE MATERIALIZED VIEW analytics.mv_lead_funnel AS
SELECT
  l.organization_id,
  date_trunc('month', l.created_at)::date AS period_start,
  count(*)                                                        AS leads_total,
  count(*) FILTER (WHERE l.status <> 'new')                       AS leads_touched,
  count(*) FILTER (WHERE l.status IN ('approved','contract_signed')) AS leads_approved,
  count(*) FILTER (WHERE l.status = 'declined')                   AS leads_declined,
  round(avg(EXTRACT(epoch FROM (l.first_response_at - l.created_at)) / 3600.0)::numeric, 2) AS avg_first_response_hours
FROM crm.lead l
GROUP BY 1, 2;
CREATE UNIQUE INDEX ON analytics.mv_lead_funnel (organization_id, period_start);

CREATE OR REPLACE FUNCTION analytics.refresh_all_views() RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  REFRESH MATERIALIZED VIEW CONCURRENTLY analytics.mv_coverage_matrix;
  REFRESH MATERIALIZED VIEW CONCURRENTLY analytics.mv_rate_trend_monthly;
  REFRESH MATERIALIZED VIEW CONCURRENTLY analytics.mv_lead_funnel;
END;
$$;

-- =====================================================================================
-- 19. ROW LEVEL SECURITY
--   Партнёр видит только свои продукты, лиды и заявки; персонал платформы — всё.
-- =====================================================================================
ALTER TABLE catalog.product        ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.offer_version  ENABLE ROW LEVEL SECURITY;
ALTER TABLE crm.lead               ENABLE ROW LEVEL SECURITY;
ALTER TABLE crm.client             ENABLE ROW LEVEL SECURITY;
ALTER TABLE org.partner_application ENABLE ROW LEVEL SECURITY;

CREATE POLICY product_staff_all ON catalog.product
  USING (ops.is_platform_staff()) WITH CHECK (ops.is_platform_staff());
CREATE POLICY product_org_scope ON catalog.product
  USING (organization_id = ops.current_org())
  WITH CHECK (organization_id = ops.current_org());

CREATE POLICY offer_version_staff_all ON catalog.offer_version
  USING (ops.is_platform_staff()) WITH CHECK (ops.is_platform_staff());
CREATE POLICY offer_version_org_scope ON catalog.offer_version
  USING (EXISTS (SELECT 1 FROM catalog.product p WHERE p.id = product_id AND p.organization_id = ops.current_org()))
  WITH CHECK (EXISTS (SELECT 1 FROM catalog.product p WHERE p.id = product_id AND p.organization_id = ops.current_org()));

CREATE POLICY lead_staff_all ON crm.lead
  USING (ops.is_platform_staff()) WITH CHECK (ops.is_platform_staff());
CREATE POLICY lead_org_scope ON crm.lead
  USING (organization_id = ops.current_org())
  WITH CHECK (organization_id = ops.current_org());
CREATE POLICY lead_client_scope ON crm.lead
  USING (EXISTS (SELECT 1 FROM crm.client c WHERE c.id = client_id AND c.user_id = ops.current_actor()));

CREATE POLICY client_self ON crm.client
  USING (user_id = ops.current_actor() OR ops.is_platform_staff())
  WITH CHECK (user_id = ops.current_actor() OR ops.is_platform_staff());

CREATE POLICY partner_app_scope ON org.partner_application
  USING (ops.is_platform_staff() OR applicant_user_id = ops.current_actor())
  WITH CHECK (ops.is_platform_staff() OR applicant_user_id = ops.current_actor());

-- =====================================================================================
-- 20. ГРАНТЫ
-- =====================================================================================
GRANT USAGE ON SCHEMA ref, iam, org, catalog, crm, market, regulatory, content, ops, analytics, audit TO raqam_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA ref, iam, org, catalog, crm, market, regulatory, content, ops TO raqam_app;
GRANT SELECT, INSERT ON ALL TABLES IN SCHEMA analytics, audit TO raqam_app;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA iam, org, catalog, crm, market, regulatory, content, ops, analytics, audit TO raqam_app;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA catalog, ops, analytics TO raqam_app;

GRANT USAGE ON SCHEMA ref, org, catalog, market, ops TO raqam_etl;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA market, ops TO raqam_etl;
GRANT SELECT ON ALL TABLES IN SCHEMA ref, org, catalog TO raqam_etl;

GRANT USAGE ON SCHEMA analytics, catalog, market, ref TO raqam_analyst;
GRANT SELECT ON ALL TABLES IN SCHEMA analytics, market, ref TO raqam_analyst;
GRANT SELECT ON catalog.v_marketplace_offer TO raqam_analyst;

ALTER DEFAULT PRIVILEGES IN SCHEMA ref, iam, org, catalog, crm, market, regulatory, content, ops
  GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO raqam_app;

-- =====================================================================================
-- 21. НАЧАЛЬНОЕ НАПОЛНЕНИЕ СПРАВОЧНИКОВ
-- =====================================================================================
INSERT INTO ref.currency (code, name_i18n, minor_unit) VALUES
  ('UZS', '{"ru":"Узбекский сум","uz":"O‘zbek so‘mi","en":"Uzbek sum"}', 2),
  ('USD', '{"ru":"Доллар США","uz":"AQSh dollari","en":"US dollar"}', 2),
  ('EUR', '{"ru":"Евро","uz":"Yevro","en":"Euro"}', 2)
ON CONFLICT DO NOTHING;

INSERT INTO ref.region (code, name_i18n, is_country_wide, sort_order) VALUES
  ('country-wide','{"ru":"Вся страна","uz":"Butun mamlakat","en":"Country-wide"}', true, 0),
  ('tashkent-city','{"ru":"город Ташкент","uz":"Toshkent shahri","en":"Tashkent city"}', false, 1),
  ('tashkent-region','{"ru":"Ташкентская область","uz":"Toshkent viloyati","en":"Tashkent region"}', false, 2),
  ('andijan','{"ru":"Андижанская область","uz":"Andijon viloyati","en":"Andijan region"}', false, 3),
  ('bukhara','{"ru":"Бухарская область","uz":"Buxoro viloyati","en":"Bukhara region"}', false, 4),
  ('fergana','{"ru":"Ферганская область","uz":"Farg‘ona viloyati","en":"Fergana region"}', false, 5),
  ('jizzakh','{"ru":"Джизакская область","uz":"Jizzax viloyati","en":"Jizzakh region"}', false, 6),
  ('kashkadarya','{"ru":"Кашкадарьинская область","uz":"Qashqadaryo viloyati","en":"Kashkadarya region"}', false, 7),
  ('khorezm','{"ru":"Хорезмская область","uz":"Xorazm viloyati","en":"Khorezm region"}', false, 8),
  ('namangan','{"ru":"Наманганская область","uz":"Namangan viloyati","en":"Namangan region"}', false, 9),
  ('navoi','{"ru":"Навоийская область","uz":"Navoiy viloyati","en":"Navoi region"}', false, 10),
  ('samarkand','{"ru":"Самаркандская область","uz":"Samarqand viloyati","en":"Samarkand region"}', false, 11),
  ('surkhandarya','{"ru":"Сурхандарьинская область","uz":"Surxondaryo viloyati","en":"Surkhandarya region"}', false, 12),
  ('sirdarya','{"ru":"Сырдарьинская область","uz":"Sirdaryo viloyati","en":"Sirdarya region"}', false, 13),
  ('karakalpakstan','{"ru":"Республика Каракалпакстан","uz":"Qoraqalpog‘iston Respublikasi","en":"Karakalpakstan"}', false, 14)
ON CONFLICT DO NOTHING;

INSERT INTO ref.contract_type (code, name_i18n, name_ar, family, is_financing, aaoifi_ss_ref, sort_order) VALUES
  ('murabaha',  '{"ru":"Мурабаха","uz":"Murobaha","en":"Murabaha"}',   'مرابحة', 'sale',        true,  'SS 8',  1),
  ('ijara',     '{"ru":"Иджара","uz":"Ijara","en":"Ijara"}',           'إجارة',  'lease',       true,  'SS 9',  2),
  ('musharaka', '{"ru":"Мушарака","uz":"Musharaka","en":"Musharaka"}', 'مشاركة', 'partnership', true,  'SS 12', 3),
  ('mudaraba',  '{"ru":"Мудараба","uz":"Muzoraba","en":"Mudaraba"}',   'مضاربة', 'partnership', false, 'SS 13', 4),
  ('wakala',    '{"ru":"Вакала","uz":"Vakola","en":"Wakala"}',         'وكالة',  'agency',      false, 'SS 23', 5),
  ('istisna',   '{"ru":"Истисна","uz":"Istisno","en":"Istisna"}',      'استصناع','sale',        true,  'SS 11', 6),
  ('salam',     '{"ru":"Салам","uz":"Salam","en":"Salam"}',            'سلم',    'sale',        true,  'SS 10', 7),
  ('qard_hasan','{"ru":"Кард аль-хасан","uz":"Qarz al-hasan","en":"Qard hasan"}','قرض حسن','sale', true, 'SS 19', 8),
  ('sukuk',     '{"ru":"Сукук","uz":"Sukuk","en":"Sukuk"}',            'صكوك',   'securities',  false, 'SS 17', 9),
  ('takaful',   '{"ru":"Такафул","uz":"Takaful","en":"Takaful"}',      'تكافل',  'insurance',   false, 'SS 26', 10)
ON CONFLICT DO NOTHING;

INSERT INTO ref.client_segment (code, name_i18n) VALUES
  ('retail',   '{"ru":"Физические лица","uz":"Jismoniy shaxslar","en":"Retail"}'),
  ('sme',      '{"ru":"Малый и средний бизнес","uz":"Kichik va o‘rta biznes","en":"SME"}'),
  ('corporate','{"ru":"Корпоративные клиенты","uz":"Korporativ mijozlar","en":"Corporate"}'),
  ('investor', '{"ru":"Инвесторы","uz":"Investorlar","en":"Investors"}')
ON CONFLICT DO NOTHING;

INSERT INTO ref.purpose (code, name_i18n) VALUES
  ('working-capital','{"ru":"Оборотный капитал","uz":"Aylanma mablag‘","en":"Working capital"}'),
  ('equipment','{"ru":"Оборудование","uz":"Uskunalar","en":"Equipment"}'),
  ('raw-materials','{"ru":"Закупка сырья","uz":"Xomashyo xaridi","en":"Raw materials"}'),
  ('auto','{"ru":"Транспорт","uz":"Transport","en":"Vehicles"}'),
  ('real-estate','{"ru":"Недвижимость","uz":"Ko‘chmas mulk","en":"Real estate"}'),
  ('consumer-goods','{"ru":"Потребительские товары","uz":"Iste’mol tovarlari","en":"Consumer goods"}'),
  ('trade-finance','{"ru":"Торговое финансирование","uz":"Savdo moliyalashtirish","en":"Trade finance"}')
ON CONFLICT DO NOTHING;

INSERT INTO ref.collateral_type (code, name_i18n) VALUES
  ('real-estate','{"ru":"Недвижимость","uz":"Ko‘chmas mulk","en":"Real estate"}'),
  ('vehicle','{"ru":"Автотранспорт","uz":"Avtotransport","en":"Vehicle"}'),
  ('equipment','{"ru":"Оборудование","uz":"Uskunalar","en":"Equipment"}'),
  ('deposit','{"ru":"Депозит","uz":"Depozit","en":"Deposit"}'),
  ('guarantee','{"ru":"Поручительство","uz":"Kafolat","en":"Guarantee"}'),
  ('none','{"ru":"Без обеспечения","uz":"Ta’minotsiz","en":"Unsecured"}')
ON CONFLICT DO NOTHING;

INSERT INTO iam.role (code, name_i18n, scope, is_system) VALUES
  ('client','{"ru":"Клиент","uz":"Mijoz","en":"Client"}','client', true),
  ('investor','{"ru":"Инвестор","uz":"Investor","en":"Investor"}','client', true),
  ('org_admin','{"ru":"Администратор организации","uz":"Tashkilot administratori","en":"Organization admin"}','organization', true),
  ('org_product_manager','{"ru":"Продуктовый менеджер","uz":"Mahsulot menejeri","en":"Product manager"}','organization', true),
  ('org_shariah_officer','{"ru":"Шариатский офицер","uz":"Shariat mutaxassisi","en":"Shariah officer"}','organization', true),
  ('org_sales','{"ru":"Менеджер по заявкам","uz":"Arizalar menejeri","en":"Sales manager"}','organization', true),
  ('platform_moderator','{"ru":"Модератор платформы","uz":"Platforma moderatori","en":"Platform moderator"}','platform', true),
  ('platform_analyst','{"ru":"Аналитик платформы","uz":"Platforma tahlilchisi","en":"Platform analyst"}','platform', true),
  ('platform_admin','{"ru":"Администратор платформы","uz":"Platforma administratori","en":"Platform admin"}','platform', true)
ON CONFLICT DO NOTHING;

INSERT INTO market.metric (code, name_i18n, unit, higher_is_better) VALUES
  ('portfolio-volume','{"ru":"Портфель исламского финансирования","uz":"Islomiy moliyalashtirish portfeli","en":"Islamic financing portfolio"}','UZS', true),
  ('avg-margin','{"ru":"Средняя наценка","uz":"O‘rtacha ustama","en":"Average margin"}','%', false),
  ('active-offers','{"ru":"Активных предложений","uz":"Faol takliflar","en":"Active offers"}','шт', true),
  ('active-organizations','{"ru":"Организаций на рынке","uz":"Bozordagi tashkilotlar","en":"Active organizations"}','шт', true),
  ('avg-decision-days','{"ru":"Средний срок решения","uz":"O‘rtacha qaror muddati","en":"Average decision time"}','дней', false)
ON CONFLICT DO NOTHING;

-- =====================================================================================
-- КОНЕЦ СХЕМЫ
-- =====================================================================================
