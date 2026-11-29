---
name: "init"
description: "Настроить проект для taskflow: изучить репозиторий и создать .claude/taskflow.json (трекер, ветки, команды тестов и линтеров) и .claude/taskflow.md (правила проекта для агентов планирования, ревью и тестов)."
---

# Настройка проекта для taskflow

`<root>` — корень плагина: `${CLAUDE_PLUGIN_ROOT}`. Если здесь видно буквально
`${CLAUDE_PLUGIN_ROOT}` (Codex и Kimi не подставляют переменную), `<root>` — каталог на два уровня
выше этого файла (`<root>/skills/init/SKILL.md`).

Цель — создать в корне репозитория `.claude/taskflow.json` и, если есть что сказать,
`.claude/taskflow.md`. Схема и смысл ключей — в `<root>/references/config.md`;
прочитай её первой. Пример заполненных файлов для Drupal-проекта —
`<root>/examples/drupal/`.

Если файлы уже есть, не перезаписывай их: покажи, что предлагаешь изменить, и правь
точечно после согласия пользователя. Во время изучения проекта ничего в нём не меняй.

## Шаг 1: Изучи проект

Собери факты, ничего не выдумывая:
- `git remote get-url origin` → `tracker.type` и `tracker.project`;
- ветка по умолчанию: `git symbolic-ref --short refs/remotes/origin/HEAD` или
  `git ls-remote --symref origin HEAD`. В `git.parentBranch` записывай имя **без**
  префикса `origin/` (`master`, а не `origin/master`);
- последние 30 коммитов (`git log --format=%s -30`) и веток
  (`git branch -r --sort=-committerdate | head -30`) → форматы коммитов и веток;
- стек: `composer.json`, `package.json`, `pyproject.toml`, `go.mod` и т.п.;
  `drupal/core*` → `stack: "drupal"`. Список профилей — каталог
  `<root>/references/stacks/`;
- `CLAUDE.md`, `AGENTS.md`, `README.md`, `docs/` → документы о тестах, качестве кода,
  процессе задач (`docs.*`);
- конфиги линтеров и тестов (`phpcs.xml*`, `phpstan.neon*`, `phpunit.xml*`, `.eslintrc*`,
  `eslint.config.*`, `pyproject.toml`, `Makefile`, `Taskfile*`, `.gitlab-ci.yml`) →
  команды `quality.*` и `tests.command`; из CI видно, какие проверки обязательны;
- где лежит собственный код, а где чужой (`vendor`, `node_modules`, ядро, contrib) →
  `quality.include` и `quality.exclude`. Помни, что `*` в шаблонах совпадает и с `/`;
- `.ddev/` → `quality.runner: "auto"` и `ddev exec` в `tests.command`;
- метки статусов в трекере. GitLab: `mcp__gitlab__list_labels` (`project_id`,
  `include_ancestor_groups: true`, `search: "Status"`, `per_page: 100`) — метки статусов
  часто заведены на уровне группы. GitHub: `gh label list -R <project> --search Status`;
- существующие проектные агенты и скиллы в `.claude/agents/` и `.claude/skills/`: их
  проектные правила — кандидаты в `.claude/taskflow.md`;
- свои хуки линтеров в `.claude/settings.json` проекта (см. шаг 3).

## Шаг 2: Предложи настройки

Составь черновик обоих файлов:
- в JSON включай только ключи, отличные от значений по умолчанию или определённые по
  фактам; не включай `quality`, если не нашёл реальных команд линтеров;
- в `.claude/taskflow.md` пиши только правила, которых нет в `CLAUDE.md` и документации
  проекта, по разделам из `config.md`. Если таких нет, файл не создавай.

Проверь, что команды запускаются, **не меняя проект и не трогая данные**:
- `quality.lint` и `quality.analyze` — на одном существующем файле из `include` (они
  только читают);
- `quality.fix` — на копии файла во временном каталоге (`mktemp -d`), а не на файле
  проекта: автоисправление переписывает файл. Если инструмент не принимает файлы вне
  проекта, ограничься проверкой версии (`--version`);
- `tests.command` — только на одном модульном (Unit) тесте или со списком тестов без
  запуска (например, `--list-tests` у PHPUnit). Не запускай тесты, которые работают с
  базой данных или живым сайтом (Kernel/Functional/ExistingSite и аналоги): они могут
  создавать и удалять данные.

Нерабочую команду не включай, а упомяни в отчёте. Команды запускай через `ddev exec`, если
проект в DDEV.

Покажи пользователю оба черновика и **за один раз задай вопросы с вариантами**
(в Claude Code — `AskUserQuestion`, до четырёх вопросов; в Kimi — `AskUserQuestion`; в
Codex — `request_user_input`, если доступен, иначе текстом с ожиданием ответа): спроси, всё ли верно, вынеся в вопрос то, что не удалось определить однозначно
(например, какие метки статусов использовать или нужно ли согласовывать план —
`planApproval`).

## Шаг 3: Запиши файлы

После согласия запиши файлы. Проверь JSON: `jq . .claude/taskflow.json`.

Если в проекте уже есть свои хуки линтеров в `.claude/settings.json`, предупреди: при
заданном `quality` хуки плагина будут дублировать их — оставь что-то одно.

Предложи добавить в `.gitignore` каталог планов (`plansDir`, по умолчанию `.claude/plans`)
и память агентов (`.claude/agent-memory/`), если их там нет, и спроси, коммитить ли
`.claude/taskflow.*` в репозиторий (обычно да: настройки общие для команды).
