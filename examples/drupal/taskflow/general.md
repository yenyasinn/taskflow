# General (example)

- Several sites on a shared codebase, `config_split`. For each change, decide whether it
  affects all sites; if so, check the templates and configuration of each one.
- Controllers get dependencies via `ContainerInjectionInterface::create()`, not as
  autowired services.
- Translations are always a `msgid` + `msgstr` pair (`docs/translations.md`).
