# Stack profile: Drupal 10/11

General rules for Drupal projects. The rules of a specific project (`CLAUDE.md`, its rule
files and stack profiles from `.claude/taskflow.json`) take precedence over this profile.

## General

- Hooks are OOP implementations with the `#[Hook]` attribute (Drupal 11.1+), not
  procedural functions in `.module`, if the project has already moved to OOP hooks.
- Services use constructor injection and autowiring (`_defaults: autowire: true`), not
  `\Drupal::service()` inside class methods (except in a static context).
- User-visible strings go through `$this->t()`, `t()` or `TranslatableMarkup`, with
  placeholders (`@var`, `%var`, `:url`), without variable interpolation.
- Data goes through the Entity API and Database API (query builder, entity query), not raw SQL.
- Render cache — cache tags, contexts, max-age. Invalidation is by tags.
- Schema and data changes go through `hook_update_N()` / `hook_post_update_NAME()`, and
  configuration through `config/sync` (export/import).
- JS for blocks loaded via AJAX — `Drupal.behaviors` + `once`, not `DOMContentLoaded`.

## Plan

For each change, decide and reflect in the plan, where applicable:
- whether an update hook or post update is needed; what happens to existing data;
- which cache tags/contexts the affected output carries and when it is invalidated;
- whether configuration (`config/sync`) changes and whether it needs to be exported; in a
  multisite with `config_split` — for which sites;
- new routes and permissions (`*.routing.yml`, `*.permissions.yml`);
- service definitions (`*.services.yml`) and the way dependencies are injected;
- which type of test is needed (Unit → Kernel → Functional/ExistingSite — the cheapest sufficient one).

## Implementation

- PHP: Drupal Coding Standards (PHPCS with the `Drupal`/`DrupalPractice` standard) and
  typing (PHPStan).
- Controllers get dependencies via `ContainerInjectionInterface::create()` or
  autowiring — whichever is the project's convention.
- Twig: follow the structure of the existing templates.

## Review

### OOP hooks
- Hooks are not implemented as procedural functions in `.module` when the project uses OOP.
- Classes with `#[Hook]` are placed correctly (`src/Hook/`) and registered if needed.
- A new procedural hook in the diff when the project already uses OOP hooks is a WARNING
  with a migration path. Do not flag old procedural hooks that the diff does not touch.

### Autowiring and DI
- No `\Drupal::service()` / `\Drupal::entityTypeManager()` in a non-static class context.
- `services.yml` is correct, `autowire: true` where applicable; dependencies are typed
  with interfaces; no `new ClassName()` for services.
- Services implementing subscribers or plugins are tagged correctly.

### Translations
- All visible strings are wrapped in `t()`/`TranslatableMarkup`; placeholders instead of
  interpolation; translation context for ambiguous strings.
- No hardcoded interface strings without a wrapper.
- If the project maintains `.po` files by hand — translations are added.

### General Drupal standards
- Entity API / Database API instead of raw PHP/SQL.
- Caching is accounted for (tags, contexts, max-age); `max-age 0` as a reaction to an
  error is a WARNING.
- No deprecated APIs (`@deprecated` in core of the current version).
- Update hook: what happens on a failure midway, whether the code assumes that the hook
  has already run; a `tableExists()` check in a hook that creates a table is redundant
  (on install the table is created by `hook_schema()`).
- New route: an explicit permission requirement (`_permission`, `_access`, `_custom_access`).
- Configuration change: whether the default value is safe on multisite sites where the
  option is not yet configured.

### PHP
- **`array_values()`.** Models often add it "just in case" after
  `array_filter()`/`array_diff()`/`unset()`, where reindexing is not needed (the array is
  only used in `foreach`). A redundant one is MINOR/SUGGESTION. A **missing** one where it
  is needed (before `json_encode()` of an array that must become a JSON list, not an
  object because of "holey" keys) is WARNING/CRITICAL depending on the JSON consumer.
- A required PHP extension is declared in the module's `composer.json` (`"ext-intl": "*"`);
  a runtime `extension_loaded()` check with a fallback implementation is not needed.
- Typed properties and `readonly` instead of dynamic properties.

## Tests

- Types: **Unit** (`UnitTestCase`, no container) → **Kernel** (`KernelTestBase`,
  container and DB without a full install) → **Functional** (`BrowserTestBase`, full
  install) → **ExistingSite** (`weitzman/drupal-test-traits`, a running site).
  Choose the cheapest sufficient one.
- Kernel: minimal `$modules`, only the needed `installEntitySchema()`/`installConfig()`/
  `installSchema()` in `setUp()`. `setUp()` runs anew for each method and for each data
  provider set, so a `DataProvider` does not save DB setups; combine related checks of one
  scenario into a single method.
- Data providers are `static`, with the `Provider` suffix and named data sets.
- PHPUnit 10+ attributes: `#[CoversClass]`, `#[Group('<module>')]`, `#[DataProvider]`.
- A module's tests live in `modules/<module>/tests/src/{Unit,Kernel,Functional,ExistingSite}/`.
- Kernel tests on PostgreSQL/MySQL need `SIMPLETEST_DB`; ExistingSite needs
  `SIMPLETEST_BASE_URL`. ExistingSite tests create and delete entities on a real database:
  do not run them on a database restored from a production dump.
