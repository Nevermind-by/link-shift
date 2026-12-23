#!/bin/bash
# Тесты чистой логики: правила, сериализация, миграция, импорт/экспорт.
set -euo pipefail
cd "$(dirname "$0")"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/linkswitch-tests.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT
swiftc -O -module-cache-path "$TMP_DIR/modules" Sources/Localization.swift Sources/Models.swift Sources/RuleStorage.swift Sources/StorageMigration.swift tests/rule-engine-tests.swift -o "$TMP_DIR/rule-engine-tests"
"$TMP_DIR/rule-engine-tests"
swiftc -O -module-cache-path "$TMP_DIR/modules" Sources/Localization.swift Sources/Models.swift Sources/RuleStorage.swift Sources/StorageMigration.swift Sources/AppIdentity.swift Sources/BrowserCatalog.swift Sources/RuleListModel.swift tests/rule-list-model-tests.swift -o "$TMP_DIR/rule-list-model-tests"
"$TMP_DIR/rule-list-model-tests"
swiftc -O -module-cache-path "$TMP_DIR/modules" Sources/Localization.swift Sources/Models.swift Sources/RuleStorage.swift Sources/StorageMigration.swift Sources/AppMenu.swift tests/app-menu-tests.swift -o "$TMP_DIR/app-menu-tests"
"$TMP_DIR/app-menu-tests"
swiftc -O -module-cache-path "$TMP_DIR/modules" Sources/Localization.swift Sources/Models.swift Sources/RuleStorage.swift Sources/StorageMigration.swift Sources/AppIdentity.swift Sources/BrowserCatalog.swift Sources/RuleDraft.swift Sources/AppIntegrations.swift Sources/RouteCheckModel.swift tests/routing-policy-tests.swift -o "$TMP_DIR/routing-policy-tests"
"$TMP_DIR/routing-policy-tests"
