COMPOSE_FILE := deploy/compose/docker-compose.yml
DEV_ENV := deploy/compose/dev.env
AUTH_ENV := deploy/compose/auth.env
E2E_COMPOSE := docker compose -f $(COMPOSE_FILE) -f deploy/compose/docker-compose.e2e.yml
IOS_SIMULATOR ?= iPhone 17e
# The URLs for ios-device. The defaults are the production URLs.
IOS_API_URL ?= https://todo.kyosifov.com
IOS_POWERSYNC_URL ?= https://todo-sync.kyosifov.com
IOS_AUTH_URL ?= https://auth.kyosifov.com
E2E_DEFINES := --dart-define=API_URL=http://localhost:28080 --dart-define=POWERSYNC_URL=http://localhost:28081 --dart-define=AUTH_URL=http://localhost:27090

.PHONY: vulncheck gosec security generate check-generated generate-app test-api test-app test stack-up stack-down ios-device e2e-stack-up e2e-stack-down e2e-web e2e-macos e2e-ios e2e-maestro

generate:
	npm --prefix schema ci --no-audit --no-fund --silent
	node schema/scripts/generate.mjs

check-generated: generate
	git diff --exit-code app/lib/data/generated api/internal/schema/types_gen.go api/internal/schema/json

generate-app:
	cd app && dart run build_runner build --delete-conflicting-outputs

test-api:
	go -C api test ./...

# Europe/Sofia has DST, so the tests of the day math see a 23 and a 25 hour day.
test-app:
	cd app && flutter analyze && TZ=Europe/Sofia flutter test

test: test-api test-app

GOVULNCHECK_VERSION := v1.10.0
GOSEC_VERSION := v2.30.0

vulncheck:
	go -C api run golang.org/x/vuln/cmd/govulncheck@$(GOVULNCHECK_VERSION) ./...

gosec:
	go -C api run github.com/securego/gosec/v2/cmd/gosec@$(GOSEC_VERSION) ./...

security: vulncheck gosec

# The compose files load dev.env and auth.env. A fresh checkout gets them from the examples.
$(DEV_ENV):
	cp $(DEV_ENV).example $(DEV_ENV)

$(AUTH_ENV):
	cp $(AUTH_ENV).example $(AUTH_ENV)

stack-up: $(DEV_ENV) $(AUTH_ENV)
	docker compose -f $(COMPOSE_FILE) up -d --build --wait

stack-down: $(DEV_ENV) $(AUTH_ENV)
	docker compose -f $(COMPOSE_FILE) down -v

# Builds a release of the iOS app and installs it on a real device.
ios-device:
	@test -n "$(IOS_TEAM)" && test -n "$(IOS_DEVICE)" || { echo "Usage: make ios-device IOS_TEAM=<Apple team id> IOS_DEVICE=<name or id from 'xcrun devicectl list devices'>" >&2; exit 1; }
	cd app && FLUTTER_XCODE_DEVELOPMENT_TEAM="$(IOS_TEAM)" flutter build ios --release \
		--dart-define=API_URL="$(IOS_API_URL)" --dart-define=POWERSYNC_URL="$(IOS_POWERSYNC_URL)" --dart-define=AUTH_URL="$(IOS_AUTH_URL)"
	xcrun devicectl device install app --device "$(IOS_DEVICE)" app/build/ios/iphoneos/Runner.app

# The e2e stack has its own database. The suites delete its data, never the dev data.
e2e-stack-up: $(DEV_ENV) $(AUTH_ENV)
	$(E2E_COMPOSE) up -d --build --wait

e2e-stack-down: $(DEV_ENV) $(AUTH_ENV)
	$(E2E_COMPOSE) down -v

e2e-web:
	npm --prefix e2e test

# Each run makes a new user on the auth service, so a run on a used stack works
# too. The test starts with a refresh token of that user.
E2E_TOKEN = defines=$$(cd e2e && node scripts/token.mjs You) || exit 1

e2e-macos: e2e-stack-up
	@$(E2E_TOKEN); cd app && flutter test integration_test -d macos $(E2E_DEFINES) $$defines

e2e-ios: e2e-stack-up
	@$(E2E_TOKEN); cd app && flutter test integration_test -d "$(IOS_SIMULATOR)" $(E2E_DEFINES) $$defines

# Builds the iOS app for the e2e stack and runs the Maestro flows on the simulator.
e2e-maestro: e2e-stack-up
	cd app && flutter build ios --simulator --debug $(E2E_DEFINES)
	xcrun simctl boot "$(IOS_SIMULATOR)" 2>/dev/null || true
	xcrun simctl install "$(IOS_SIMULATOR)" app/build/ios/iphonesimulator/Runner.app
	@args=$$(cd e2e && node scripts/token.mjs Maestro --maestro) || exit 1; \
		cd e2e/maestro && maestro test $$args smoke.yaml
