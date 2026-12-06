.DEFAULT_GOAL := help

SHFMT_FLAGS := -i 2 -ci -bn
SHELL_FILES := $(shell find scripts -type f -name '*.sh' | sort) tests/helpers.bash
MARKDOWN := $(shell find . -type f -name '*.md' -not -path './.git/*' | sort)
JSON_FILES := $(shell find . -type f -name '*.json' -not -path './.git/*' -not -path './node_modules/*' | sort)

.PHONY: help lint test shellcheck shfmt-check shfmt fmt json markdown

help:
	@printf '%s\n' \
	  'lint          shellcheck, shfmt, JSON, and markdownlint' \
	  'test          bats tests' \
	  'fmt           rewrite scripts with shfmt' \
	  'shellcheck    run shellcheck' \
	  'shfmt-check   fail if shfmt would change a file' \
	  'json          parse every JSON file' \
	  'markdown      run markdownlint'

lint: shellcheck shfmt-check json markdown

test:
	bats tests

shellcheck:
	shellcheck --shell=bash --severity=style -x -P scripts $(SHELL_FILES)

shfmt-check:
	shfmt -d $(SHFMT_FLAGS) $(SHELL_FILES)

shfmt:
	shfmt -w $(SHFMT_FLAGS) $(SHELL_FILES)

fmt: shfmt

json:
	@set -eu; \
	for f in $(JSON_FILES); do \
	  printf 'json %s\n' "$$f"; \
	  python3 -m json.tool "$$f" >/dev/null; \
	done

markdown:
	markdownlint --config .markdownlint.yaml $(MARKDOWN)
