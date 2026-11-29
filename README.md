# Duo

Личное приложение для iPhone: тренды, wishlist и идеи для двоих. Нативное — Swift, SwiftUI, SwiftData.
Без аккаунта, без сервера, без ИИ и трекеров: всё хранится на телефоне.

- **Тренды** — ссылка из TikTok, Instagram, Pinterest, YouTube → обложка, название, автор, категории. Сетка в две колонки, коллекции, отметка «снято», своё фото или видео.
- **Wishlist** — три списка (её, мои, наши), добавление ссылкой, фото или названием; экспорт выбранного картинкой, PDF со ссылками или текстом.
- **Идеи** — всё, что хочется сделать вместе; коллекции общие с трендами; случайная идея из невыполненных.

## Установка и обновления

Источник SideStore: `https://raw.githubusercontent.com/frizi5995-eng/duo/main/sidestore/source.json`
Последняя версия: [GitHub Releases](https://github.com/frizi5995-eng/duo/releases/latest)

Подробно: [docs/INSTALL_IPHONE.md](docs/INSTALL_IPHONE.md) · проверки: [docs/TEST_REPORT.md](docs/TEST_REPORT.md) ·
аудит перед публикацией: [docs/SECURITY_AUDIT.md](docs/SECURITY_AUDIT.md) · история версий: [CHANGELOG.md](CHANGELOG.md)

## Сборка и выпуск

Код пишется на Windows; компилирует, тестирует и выпускает его GitHub Actions на стандартном бесплатном раннере
macOS (`xcode-27`). Репозиторий публичный, поэтому минуты не расходуются.

1. Поднять `MARKETING_VERSION` и `CURRENT_PROJECT_VERSION` в `project.yml`, добавить раздел версии в `CHANGELOG.md`.
2. Actions → **iOS build** → **Run workflow**, отметить **release**.
3. Workflow собирает приложение, проверяет обновление с предыдущей версии, гоняет все тесты, собирает IPA и только
   если всё зелёное — публикует релиз и обновляет источник SideStore.
4. После выпуска поменять `PREVIOUS_RELEASE` в `.github/workflows/ios.yml` на новый тег.

На Mac (не обязательно): `brew install xcodegen && xcodegen generate && open Duo.xcodeproj`.
Тесты ядра: `cd Packages/DuoCore && swift test` (работает и на Linux).

## Сохранность данных

- **Bundle ID постоянный:** `app.duo.personal.408r38` (`Config/Base.xcconfig`). Его нельзя менять никогда.
- **Схема базы `DuoSchemaV1` заморожена.** Тест `DataSafetyTests.testSchemaV1IsUnchanged` падает при любом
  случайном изменении моделей. Изменения схемы — только через `DuoSchemaV2` и этап миграции в `DuoMigrationPlan`
  (порядок описан в `Duo/Models/Schema.swift`).
- **Копия перед обновлением:** `StoreGuard` копирует базу перед первым открытием новой сборкой.
- **Ничего не удаляется при ошибке:** если база не открывается, показывается экран восстановления.
- **Тест обновления:** каждая сборка ставит предыдущий релиз на симулятор, заполняет его данными, ставит новую
  сборку поверх и проверяет тренды, обложки, заметки, коллекции, желания, идеи и копию базы.

## Устройство проекта

```
project.yml                 описание проекта для XcodeGen (Duo.xcodeproj генерируется и в git не хранится)
Config/Base.xcconfig        постоянный bundle id
Packages/DuoCore/           логика на Foundation с тестами: ссылки, метаданные, резервная копия, экспорт
Duo/
    App/                    точка входа, общее состояние, три вкладки, экран восстановления
    Models/Schema.swift     модели SwiftData (V1, заморожена) и план миграций
    Services/               хранилище, StoreGuard, медиафайлы, сеть, экспорт, резервные копии, действие для «Команд»
    DesignSystem/Theme.swift
    Features/               Trends, Wishlist, Ideas, QuickAdd, Collections, Settings
DuoTests/                   тесты на настоящем хранилище SwiftData, в т. ч. DataSafetyTests
DuoUITests/                 сквозные сценарии со скриншотами и UpgradeTests
scripts/ci/                 выбор симулятора, проверка IPA, отчёт, источник SideStore
scripts/get-latest-ipa.ps1  скачать последнюю версию на Windows
sidestore/source.json       источник обновлений SideStore (обновляется при выпуске)
```

## Лицензия

[MIT](LICENSE)
