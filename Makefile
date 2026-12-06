COMPOSE_FILE := deploy/compose/docker-compose.yml
DEV_ENV := deploy/compose/dev.env
E2E_COMPOSE := docker compose -f $(COMPOSE_FILE) -f deploy/compose/docker-compose.e2e.yml
IOS_SIMULATOR ?= iPhone 17e
E2E_DEFINES := --dart-define=API_URL=http://localhost:28080 --dart-define=POWERSYNC_URL=http://localhost:28081

.PHONY: generate check-generated generate-app test-api test-app test stack-up stack-down e2e-stack-up e2e-stack-down e2e-web e2e-macos e2e-ios e2e-maestro

generate:
	npm --prefix schema ci --no-audit --no-fund --silent
	node schema/scripts/generate.mjs

check-generated: generate
	git diff --exit-code app/lib/data/generated api/internal/schema/types_gen.go api/internal/schema/json

generate-app:
	cd app && dart run build_runner build --delete-conflicting-outputs

test-api:
	go -C api test ./...

test-app:
	cd app && flutter analyze && flutter test

test: test-api test-app

# The compose files load dev.env. A fresh checkout gets it from the example.
$(DEV_ENV):
	cp $(DEV_ENV).example $(DEV_ENV)

stack-up: $(DEV_ENV)
	docker compose -f $(COMPOSE_FILE) up -d --build --wait

stack-down: $(DEV_ENV)
	docker compose -f $(COMPOSE_FILE) down -v

# The e2e stack has its own database. The suites delete its data, never the dev data.
e2e-stack-up: $(DEV_ENV)
	$(E2E_COMPOSE) up -d --build --wait

e2e-stack-down: $(DEV_ENV)
	$(E2E_COMPOSE) down -v

e2e-web:
	npm --prefix e2e test

# Each run invites a new user, so a run on a used stack works too. The test
# finishes the invite and computes the TOTP codes from its secret.
E2E_INVITE = email=you-$$(date +%s)@example.com; \
	url=$$($(E2E_COMPOSE) exec -T api /tgapi admin invite $$email You) || exit 1; \
	defines="--dart-define=INVITE_EMAIL=$$email --dart-define=INVITE_TOKEN=$${url\#\#*token=}"

e2e-macos: e2e-stack-up
	@$(E2E_INVITE); cd app && flutter test integration_test -d macos $(E2E_DEFINES) $$defines

e2e-ios: e2e-stack-up
	@$(E2E_INVITE); cd app && flutter test integration_test -d "$(IOS_SIMULATOR)" $(E2E_DEFINES) $$defines

# Builds the iOS app for the e2e stack and runs the Maestro flows on the simulator.
e2e-maestro: e2e-stack-up
	cd app && flutter build ios --simulator --debug $(E2E_DEFINES)
	xcrun simctl boot "$(IOS_SIMULATOR)" 2>/dev/null || true
	xcrun simctl install "$(IOS_SIMULATOR)" app/build/ios/iphonesimulator/Runner.app
	@args=$$(cd e2e && node maestro/new-user.mjs Maestro) || exit 1; \
		cd e2e/maestro && maestro test $$args smoke.yaml
