# HANDOFF — ISFIDA.UZ Islamic Finance Platform

## 1. What this project is

A high-fidelity **UI mockup / clickable prototype of ISFIDA.UZ** — "Islamic Finance Database", positioned as the first islamic-finance database & marketplace for Uzbekistan. Interface language is **Russian** (with RU/UZ/EN switcher in the UI chrome; only RU copy is written).

It is a design artifact, not a running app: no backend, no real data. All content is realistic mock data (real Uzbek institutions: Hamkorbank, Trast Muamalat, Taiba Finance, Uzbek Leasing, IMAN, Mikro Leasing; AAOIFI / IFSB / CBU regulatory references).

Two audiences are modelled:
- **Business/investor side** — finds and compares sharia-compliant financing offers.
- **Bank/partner side** — publishes offers, gets leads, passes platform moderation.

## 2. Files that matter

| File | Role |
| --- | --- |
| **`Islamic Finance Platform.dc.html`** | ⭐ **THE SOURCE OF TRUTH.** Single Design Component, ~4100 lines, all 22 screens. Edit this. |
| `Islamic Finance Platform -standalone-src-.dc.html` | Copy of the above prepared for offline bundling (adds a `<template id="__bundler_thumbnail">` in `<helmet>`). Regenerate from the main file when exporting; do not develop here. |
| `RAQAM.UZ Islamic Finance Platform.html` | Bundled standalone export (self-contained, offline). Generated output — never hand-edit. |
| `Mizan Islamic Finance Platform.html` | Older bundled export from an earlier naming round ("Mizan"). Superseded; keep or delete. |
| `db/raqam_schema.sql` | ~1700-line enterprise PostgreSQL 16 DDL for the real platform: 11 schemas (`ref, iam, org, catalog, crm, market, regulatory, content, ops, audit, analytics`), DB roles, domains, enums, partitioning, RLS, views. Written to accompany the mockup. |
| `_ds/industry-…/` | The bound **Industry** design system bundle (`styles.css`, `_ds_bundle.js`). |
| `support.js`, `doc-page.js`, `assets/photo.jpg` | Runtime / starter files. Don't author `support.js`. |
| `uploads/` | Source material from the user: ISFIDA MC presentation (pptx), spreadsheets of financial institutions and their products, consulting-company list, telegram channels of leasing/takaful firms, plus hand-drawn sketches (`draw-*.png`). Read these before inventing new data. |

**Naming history:** the product was called *Mizan*, then *RAQAM.UZ*, and finally **ISFIDA.UZ**. Bundle filenames still carry the old names — the in-UI brand is ISFIDA.UZ. Rename exports if that bothers the client.

## 3. Screens (22, switched by `state.screen`)

Left sidebar / top nav in the mockup lists them numbered:

`home` Главная (guest landing) · `signin` · `signup` · `onboard` Анкета бизнеса (2/3) · `01 dash` Дашборд · `02 market` Маркетплейс · `03 detail` Карточка продукта · `04 compare` Сравнение · `05 banks` Организации рынка · `06 law` Регуляторика · `07 rates` Ставки и аналитика · `08 profile` Профиль · `09 bank` Кабинет банка · `10 mobile` Мобильная версия · `11 bsignin` Банк: вход · `12 bsignup` Банк: подключение · `13 offer` Отправка предложения · `14 mod` Модерация платформы · `15 edu` Образование · `16 library` Библиотека и клуб · `17 jobs` Вакансии · `18 eco` Консалтинг и каналы

Header identity swaps with the screen (`acctName/acctOrg/leftLabel`): business user Отабек Азизов (Silk Agro), bank PM Дилноза Юсупова (Hamkorbank), platform moderator Азиза Носирова.

## 4. Architecture

Single DC — `<x-dc>` template + one `class Component extends DCLogic`.

- **State** (line ~2813): `screen, detailId, role ('biz'|'inv'), lang, query, type, segment, region, maxMargin, amount, compare[], lawTab, sidebar, more, bankTab, jobFilter…`
- **Data** lives in the logic file: `const P = [...]` is the product/offer array; per-screen arrays (`bankKpis, bankOffers, allLaws, leads, recos, courses, mobileTabs…`) are built inside `renderVals()` and exposed by name.
- **Screen switching** is `showDash / showMarket / showDetail …` booleans consumed by `<sc-if>`; navigation handlers come from `this.go(key)`.
- **Props / tweaks**: `accentGreen` (#1f6b4a) and `accentGold` (#b58a3a) color props, applied to CSS variables in `applyTheme()` from `componentDidMount`.

## 5. Visual system

Bound design system is **Industry** (steel-blue wireframe/blueprint aesthetic, Barlow Condensed + Barlow). It is loaded in `<helmet>` and its component classes are used throughout: `.card.blueprint` + four `<i class="corner tl/tr/bl/br">` registration marks, `.btn/.btn-primary/.btn-ghost`, `.tag/.tag-accent/.tag-accent-2/.tag-neutral`, `.table`, `.field/.input`, `.duotone`.

**The accent ramp is deliberately re-tokenized in `<helmet>`** — Industry's steel blue is overridden with an islamic-finance **deep green** (`--color-accent` #1f6b4a, dark field `--color-accent-900` #0a2a1d) plus a **gold** second accent (`--gold` #b58a3a). Ground stays light (#f4f4f2). Keep this: it is the project's identity. Everything else (square corners, hairline borders, corner marks, no surface fill on cards, condensed headings) follows Industry unchanged.

Local additions in `<helmet>`: blueprint grid backgrounds (`.gridbg`, `.gridbg-dark`), a gold cursor glow, `.rise` / `.spark` / `.gbar` / `marquee` keyframes, `.lift` hover, and responsive nav collapse (`.nav-optional` → "Ещё ▾" under 1180px, `.util-optional` under 1240px).

## 6. Instructions for the next designer

1. **Edit only `Islamic Finance Platform.dc.html`**, with `dc_html_str_replace` / `dc_js_str_replace` — it is huge; targeted edits only, never a full rewrite. Grep for the screen's `show…` flag or a Russian label to find your spot.
2. **Inline styles only.** No CSS classes beyond the Industry ones already in use; no new stylesheet. Template holes are dotted lookups only — compute everything in `renderVals()`.
3. **All copy is Russian.** Match the existing register: dry, institutional, no marketing fluff, no emoji. Financial terms transliterated (мурабаха, иджара, мушарака, мудараба, вакала, сукук, такафул, ибра, фетва/шариатское заключение).
4. **Keep the trust vocabulary** on every offer: sharia badge, fatwa/заключение validity date, license number, "данные носят информационный характер и не являются публичной офертой" disclaimer. This is the design's core argument.
5. **Don't invent institutions or rates** — pull from `uploads/` spreadsheets or ask the user. Existing numbers (17–22% наценка for МСБ, 12–14% ICD currency line, 15–27% мудараба placement) were derived from those files.
6. Add new screens as another `screen` key + nav entry + `<sc-if>` block; do **not** split into child DCs.
7. For a new offline export: copy the main DC to the `-standalone-src-` file, keep the `__bundler_thumbnail` template, then bundle it.
8. Dates in the mock are Aug 2026 — keep them internally consistent if you touch them.
