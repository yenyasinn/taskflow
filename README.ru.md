# taskflow — плагин Claude Code, Codex и Kimi Code для полного цикла разработки задачи

[English version](README.md)

Скиллы и три субагента, которые доводят задачу из трекера до Merge Request в любом
репозитории:

задача из GitLab/GitHub → ветка от родительской ветки → план с тремя раундами
самопроверки (и независимой рецензией для нетривиальных задач) → согласование плана
(настраивается) → реализация → тесты → линтеры → ревью агентом в цикле до чистого
результата → коммиты → пуш и MR → смена меток статуса задачи.

Инструкции скиллов и агентов написаны на английском; с пользователем скилл говорит на его
языке, а правила проекта можно писать на любом языке.

## Состав

| Компонент | Claude Code | Codex | Kimi Code | Что делает |
|---|---|---|---|---|
| `skills/develop` | `/taskflow:develop` | `$taskflow:develop` | `/skill:taskflow:develop` | полный цикл задачи |
| `skills/init` | `/taskflow:init` | `$taskflow:init` | `/skill:taskflow:init` | создаёт настройки проекта |
| `skills/plan-architect` | `/taskflow:plan-architect` | `$taskflow:plan-architect` | `/skill:taskflow:plan-architect` | быстрый запуск `plan-architect`: черновик, ревью, доработка, дополнение |
| `skills/code-reviewer` | `/taskflow:code-reviewer` | `$taskflow:code-reviewer` | `/skill:taskflow:code-reviewer` | быстрый запуск `code-reviewer` на текущих изменениях |
| `skills/test-writer` | `/taskflow:test-writer` | `$taskflow:test-writer` | `/skill:taskflow:test-writer` | быстрый запуск `test-writer` на текущих изменениях |
| `agents/plan-architect.md` | `taskflow:plan-architect` | файл роли для субагента | агент плагина | план: составление, рецензия, доработка, исправление |
| `agents/code-reviewer.md` | `taskflow:code-reviewer` | файл роли для субагента | агент плагина | ревью диффа, полный и компактный отчёт |
| `agents/test-writer.md` | `taskflow:test-writer` | файл роли для субагента | агент плагина | модульные и интеграционные тесты |
| `hooks/` | — | — | — | линтеры после правки, перед ответом и по запросу |
| `references/config.md` | — | — | — | схема настроек проекта |
| `references/stacks/drupal.md` | — | — | — | правила Drupal для плана, реализации, ревью и тестов |
| `examples/drupal/` | — | — | — | пример настроек Drupal-проекта |

## Как плагин узнаёт о проекте

Сам плагин ничего не знает о проекте. Всё проектное он берёт из файлов в репозитории
(подробно — [references/config.md](references/config.md), на английском):

- `.claude/taskflow.json` — трекер и метки статусов, родительская ветка, форматы ветки,
  коммита и MR, режим согласования плана, команды тестов и линтеров и где лежат правила;
- файлы правил проекта по ролям из ключа `rules` (например, `.claude/taskflow/*.md`): что
  учесть в плане, как писать код, свои пункты ревью, соглашения тестов, напоминания после
  MR; подробно — «Как расширять правила» ниже.

Кроме того, агенты читают `CLAUDE.md` проекта и профили стека: свои в проекте
(`stackProfiles`) и плагина из `references/stacks/`.

Без этих файлов скилл работает на автоопределении (трекер и проект — по `origin`, ветка —
по `origin/HEAD`, стеки — по `composer.json`, `package.json` и т. п.), не меняет статусы задач, а проверки линтеров
выключены. Создать файлы: `/taskflow:init` в нужном проекте.

## Как расширять правила

### Слои и приоритет

Правила лежат в четырёх слоях, при расхождении побеждает верхний:

1. `CLAUDE.md` проекта и документы, которые он импортирует;
2. правила проекта — файлы из `rules` в `.claude/taskflow.json`;
3. профили стека проекта — файлы из `stackProfiles`;
4. профили стеков плагина `references/stacks/<стек>.md`, выбранные ключом `stack`; при
   нескольких стеках побеждает указанный раньше.

### Ключи `.claude/taskflow.json`

| Ключ | Что это | Пример |
|---|---|---|
| `rules` | правила проекта по ролям: «роль → список файлов»; файл целиком относится к своей роли | `"code-reviewer": [".claude/taskflow/code-reviewer.md"]` |
| `stackProfiles` | свои профили стека в проекте: один файл с разделами General, Plan, Implementation, Review, Tests | `[".claude/stacks/drupal.md"]` |
| `stack` | профили в плагине: одно имя или список для нескольких стеков; на файл проекта указать им нельзя | `"drupal"` или `["drupal", "js"]` → `references/stacks/drupal.md`, `references/stacks/js.md` |
| `docs` | справочник «тема → документ»: `tests`, `quality`, `workflow` и свои темы | `"tests": "docs/phpunit-test.md"` |

Пути — от корня репозитория, отсутствующий файл пропускается.

### Кто что читает

| Кто | `rules` | Профили стека (разделы) | `docs` |
|---|---|---|---|
| `develop`, реализация (шаг 4) | `general`, `implementation` | General, Implementation | `tests`, `quality`, `workflow` |
| `develop`, шаг плана | `plan-review` | — | — |
| `develop`, после MR | `after-mr` | — | — |
| `plan-architect` | `general`, `plan-architect` | General, Plan | все темы, в том числе свои |
| `code-reviewer` | `general`, `code-reviewer` | General, Review | `tests` (если в диффе есть тесты) |
| `test-writer` | `general`, `test-writer` | General, Tests | `tests` (читает целиком) |

Правило, которое никто не читает, молча не действует, поэтому ключ выбирают по тому, кто
должен правило выполнить. Через `docs` правило ревьюеру и автору тестов не передать: свою
тему видит только `plan-architect`.

### Куда положить правило

| Правило | Куда |
|---|---|
| для этого проекта, всем ролям | `rules.general` |
| как писать код | `rules.implementation`; чтобы ревьюер его проверял — ещё строка в `rules.code-reviewer` или само правило в `general` |
| что учесть в плане | `rules.plan-architect` |
| проектный пункт ревью | `rules.code-reviewer` |
| особенности тестов проекта | `rules.test-writer`; как вообще писать и запускать тесты — `docs.tests` |
| когда плану нужна независимая рецензия | `rules.plan-review` |
| напоминание после MR | `rules.after-mr` |
| правила стека, особые для этого проекта | раздел файла из `stackProfiles` |
| для всех проектов на стеке | раздел `references/stacks/<стек>.md` в плагине |

Пример:

```json
{
  "stack": ["drupal", "js"],
  "stackProfiles": [".claude/stacks/drupal.md", ".claude/stacks/js.md"],
  "rules": {
    "general": [".claude/taskflow/general.md"],
    "plan-architect": [".claude/taskflow/plan-architect.md"],
    "implementation": [".claude/taskflow/implementation.md"],
    "code-reviewer": [".claude/taskflow/code-reviewer.md"],
    "test-writer": [".claude/taskflow/test-writer.md"],
    "plan-review": [".claude/taskflow/plan-review.md"],
    "after-mr": [".claude/taskflow/after-mr.md"]
  }
}
```

### `.claude/taskflow.md` (один файл)

Без `rules` плагин читает прежний единый файл `.claude/taskflow.md` с разделами «General»,
«Plan», «Plan review is needed if», «Review», «Tests», «After MR» (названия можно писать
по-русски). Если `rules` задан, файл не читается. `/taskflow:init` предлагает разнести его
по файлам ролей.

### Несколько стеков

У проекта часто больше одного стека, например Drupal на бэкенде и JS на фронтенде. Перечислите
все, основной первым: `"stack": ["drupal", "js"]`. Каждый читатель берёт свои разделы из
каждого профиля, а имя без профиля в плагине пропускается. Автоопределение (если `stack` не
задан) тоже собирает все узнанные стеки. Свои правила проекта для каждого стека — в
`stackProfiles`, по файлу на стек.

### Новый стек

Новый стек в плагине — это новый файл `references/stacks/<стек>.md` с разделами General,
Plan, Implementation, Review и Tests и его имя в `stack` проекта (или автоопределение в
`skills/init` и скилле `develop`, если стек узнаётся по файлу в репозитории).

## Установка

```bash
claude plugin marketplace add <путь к этому репозиторию>
claude plugin install taskflow@yenyasinn --scope user
```

Маркетплейс локальный, поэтому правки в этом репозитории подхватываются без
переустановки: в новой сессии или после `/reload-plugins`.

Для работы с GitLab нужен MCP-сервер `gitlab`, для GitHub — `gh`.

## Использование

```
/taskflow:init                  # один раз в проекте
/taskflow:develop 1234          # номер задачи
/taskflow:develop https://gitlab.example.com/group/project/-/issues/1234
/taskflow:develop <описание задачи текстом>
```

Каждого агента можно запустить и отдельно, без полного цикла:

```
/taskflow:plan-architect 1234                       # черновик плана (задача, URL или текст)
/taskflow:plan-architect review .claude/plans/x.md  # независимое ревью плана
/taskflow:plan-architect revise .claude/plans/x.md  # доработка плана по замечаниям
/taskflow:code-reviewer                             # ветка против родителя + незакоммиченное + новые файлы
/taskflow:code-reviewer light src/Foo.php           # лёгкая модель, только эти пути
/taskflow:code-reviewer main..HEAD 1234             # диапазон коммитов, сверка с задачей
/taskflow:test-writer                               # тесты для текущих изменений
/taskflow:test-writer src/Service/Export.php замокать HTTP-клиент
```

## Codex (экспериментально)

Тот же репозиторий работает и как плагин Codex: Codex читает маркетплейс в формате
Claude из `.claude-plugin/`.

```bash
codex plugin marketplace add <путь к этому репозиторию>   # или: yenyasinn/taskflow
codex plugin add taskflow@yenyasinn
```

Скилл вызывается как `$taskflow:develop 1234` (или `$taskflow:init`, `$taskflow:plan-architect`, `$taskflow:code-reviewer`, `$taskflow:test-writer`).

Отличия от Claude Code:

- Codex копирует плагин в свой кеш, поэтому после правок в репозитории снова выполните
  `codex plugin add taskflow@yenyasinn`;
- хуки плагина запускаются только после того, как вы просмотрите и одобрите их в `/hooks`;
- агентов из плагина Codex не загружает. Скилл запускает обычного субагента
  (`spawn_agent`) и велит ему следовать файлу роли `agents/<роль>.md`. Памяти у агентов там нет;
- вопросы с вариантами задаются через `request_user_input`, если он доступен, иначе текстом.

Сквозной прогон в живой сессии Codex ещё не проводился.

## Kimi Code (экспериментально)

Манифест плагина для Kimi Code — `kimi.plugin.json` в корне репозитория: в нём описаны
скиллы, агенты и хуки.

```
/plugins install https://github.com/yenyasinn/taskflow
```

Скилл вызывается как `/skill:taskflow:develop 1234` (или `/skill:taskflow:init`).

Отличия от Claude Code:

- хук `PostToolUse` в Kimi только наблюдает: результат линтера после правки до агента не
  доходит, поэтому проверку обеспечивают ручной скрипт и хук `Stop`;
- поле `model` у агентов Kimi игнорирует, ревью на облегчённой модели недоступно;
- во входе хука `Stop` у Kimi нет `stop_hook_active`, поэтому счётчик защиты от
  зацикливания сбрасывает хук `UserPromptSubmit`;
- памяти у агентов там нет.

Сделано по документации, в живой сессии Kimi не проверялось (имена агентов и инструментов
правки файлов, возможно, придётся поправить).

## Согласование плана

Ключ `planApproval` в `.claude/taskflow.json` задаёт, спрашивать ли пользователя:

- `always` (по умолчанию) — всегда;
- `on-questions` — только если у плана есть открытые вопросы или рецензия оставила замечания;
- `never` — не спрашивать: по открытым вопросам выбирается вариант, рекомендованный
  агентом планирования, решения записываются в план и описание MR. Скилл всё равно
  остановится, если рецензия оставила критичные замечания или у вопроса нет
  рекомендованного варианта.

## Проверка качества кода

Проверки включаются только в репозиториях, где в `.claude/taskflow.json` есть раздел
`quality`; в остальных хуки ничего не делают. Настраиваются три команды и список других
проверок:

- `fix` — автоисправление (например, phpcbf), после каждой правки файла;
- `lint` — проверка стиля (например, PHPCS), после каждой правки, перед ответом и при
  ручной проверке;
- `analyze` — статический анализ (например, PHPStan), перед ответом и при ручной проверке.

Другие проверки — в `quality.checks`, у каждой свои фильтры файлов. Например, орфография по
коду и документации или проверка переводов по всему проекту:

```json
"checks": [
  {"name": "spelling", "command": "node_modules/.bin/cspell --no-progress --no-summary",
   "include": ["app/*", "docs/*"]},
  {"name": "translations", "command": "php scripts/translations-validate.php",
   "include": ["app/*", "translations/*"], "files": false}
]
```

Проверка по файлам (по умолчанию) получает подходящие файлы в конце команды и запускается
и после каждой правки. Проверка всего проекта (`files: false`) запускается один раз перед
ответом и при ручной проверке, если изменился хотя бы один её файл. Команда — массив строк
или одна строка, которая выполняется через `bash -c`. Подробно —
[references/config.md](references/config.md).

Как они запускаются:

- скилл `develop` вызывает `hooks/quality-check.sh` с файлами задачи перед ревью и перед
  коммитом. Это и есть основная проверка: хук `Stop` срабатывает только в конце хода, а
  это может быть уже после пуша;
- хук `Stop` проверяет только файлы, которые правила сессия, и не трогает постоянные
  локальные правки разработчика;
- каждый файл проверяется по настройкам того git-репозитория, в котором он лежит, поэтому
  работает и рабочая папка с несколькими репозиториями;
- если инструмент не запускается (нет бинарника, остановлен DDEV), проверка сообщает об
  этом, но не блокирует работу;
- после трёх неудачных попыток исправления за один ход хук `Stop` даёт агенту закончить
  ответ.

Если в проекте уже есть свои хуки линтеров в `.claude/settings.json`, оставьте что-то одно.

**Безопасность:** хуки без вопросов выполняют команды из `.claude/taskflow.json` того
репозитория, в котором вы работаете. Прежде чем работать с чужой веткой (например, внешнего
MR) или в репозитории, которому вы не доверяете, проверьте этот файл.

Если агент не может исправить нарушения и больше ничего не меняет, хук `Stop` повторно не
блокирует, а один раз показывает сообщение. В старом коде с множеством давних нарушений
задайте `quality.fixScope: "new"`, чтобы автоисправление не переформатировало существующие
файлы целиком.

Нужны `jq` и `git`. Совместимы с bash 3.2 (macOS). Тесты: `tests/hooks-test.sh`.

## Память агентов

В Claude Code агенты используют `memory: local`: заметки каждого разработчика о проекте
хранятся в `.claude/agent-memory-local/` и не предназначены для коммита (у субагентов Codex
и Kimi памяти нет). Добавьте этот каталог в `.gitignore` вместе с каталогом планов (по
умолчанию `.claude/plans`).

## Лицензия

[MIT](LICENSE)
