PREFIX ?= $(HOME)/.local
SHARE = $(PREFIX)/share/slurmctl
LIB = $(wildcard lib/*.sh) lib/spec.tsv lib/defaults.toml
# The recipes read these paths from the environment, so a path is never part of a command's text
export PREFIX SHARE

.PHONY: install uninstall docs readme test

install: man/slurmctl.1
	mkdir -p "$$SHARE/lib" "$$PREFIX/bin" "$$PREFIX/share/man/man1" "$$PREFIX/share/bash-completion/completions" \
	  "$$PREFIX/share/fish/vendor_completions.d" "$$PREFIX/share/zsh/site-functions"
	install -m 755 slurmctl "$$SHARE/slurmctl"
	rm -rf "$$SHARE/lib" "$$SHARE/libexec"
	mkdir -p "$$SHARE/lib"
	install -m 644 $(LIB) "$$SHARE/lib/"
	git describe --always --dirty > "$$SHARE/VERSION"
	ln -sf "$$SHARE/slurmctl" "$$PREFIX/bin/slurmctl"
	install -m 644 man/slurmctl.1 "$$PREFIX/share/man/man1/slurmctl.1"
	python3 -B docs/pages.py install-man slurmctl "$$PREFIX/share/man/man1"
	install -m 644 completions/slurmctl.bash "$$PREFIX/share/bash-completion/completions/slurmctl"
	install -m 644 completions/slurmctl.fish "$$PREFIX/share/fish/vendor_completions.d/slurmctl.fish"
	install -m 644 completions/_slurmctl "$$PREFIX/share/zsh/site-functions/_slurmctl"

uninstall:
	rm -f "$$PREFIX/bin/slurmctl" "$$PREFIX/share/man/man1/slurmctl.1" \
	  "$$PREFIX/share/bash-completion/completions/slurmctl" "$$PREFIX/share/fish/vendor_completions.d/slurmctl.fish" \
	  "$$PREFIX/share/zsh/site-functions/_slurmctl"
	python3 -B docs/pages.py uninstall-man slurmctl "$$PREFIX/share/man/man1"
	rm -rf "$$SHARE/lib" "$$SHARE/libexec" "$$SHARE/slurmctl" "$$SHARE/VERSION"

# The pages are made from the help of slurmctl and docs/*.rst, and the help in the README from the same help
docs:
	python3 -B docs/pages.py write

readme:
	{ sed '/^<!-- help -->$$/q' README.md; echo '```'; ./slurmctl --help; echo '```'; \
	  sed -n '/^<!-- \/help -->$$/,$$p' README.md; } > README.md.tmp && mv README.md.tmp README.md

test:
	bash tests/run.sh
