PREFIX ?= $(HOME)/.local
SHARE = $(PREFIX)/share/slurmctl
LIB = $(wildcard lib/*.sh lib/*.awk) lib/spec.tsv lib/defaults.toml
# The recipes read these paths from the environment, so a path is never part of a command's text. DESTDIR is a stage that
# stands before each path written, but not in the link of bin.
export DESTDIR PREFIX SHARE

.PHONY: install uninstall docs readme test

install: man/slurmctl.1
	mkdir -p "$$DESTDIR$$SHARE/lib" "$$DESTDIR$$PREFIX/bin" "$$DESTDIR$$PREFIX/share/man/man1" \
	  "$$DESTDIR$$PREFIX/share/bash-completion/completions" "$$DESTDIR$$PREFIX/share/fish/vendor_completions.d" \
	  "$$DESTDIR$$PREFIX/share/zsh/site-functions"
	install -m 755 slurmctl "$$DESTDIR$$SHARE/slurmctl"
	rm -rf "$$DESTDIR$$SHARE/lib" "$$DESTDIR$$SHARE/libexec"
	mkdir -p "$$DESTDIR$$SHARE/lib"
	install -m 644 $(LIB) "$$DESTDIR$$SHARE/lib/"
	git describe --always --dirty > "$$DESTDIR$$SHARE/VERSION"
	ln -sf "$$SHARE/slurmctl" "$$DESTDIR$$PREFIX/bin/slurmctl"
	install -m 644 man/slurmctl.1 "$$DESTDIR$$PREFIX/share/man/man1/slurmctl.1"
	python3 -B docs/pages.py install-man slurmctl "$$DESTDIR$$PREFIX/share/man/man1"
	install -m 644 completions/slurmctl.bash "$$DESTDIR$$PREFIX/share/bash-completion/completions/slurmctl"
	install -m 644 completions/slurmctl.fish "$$DESTDIR$$PREFIX/share/fish/vendor_completions.d/slurmctl.fish"
	install -m 644 completions/_slurmctl "$$DESTDIR$$PREFIX/share/zsh/site-functions/_slurmctl"

uninstall:
	rm -f "$$DESTDIR$$PREFIX/bin/slurmctl" "$$DESTDIR$$PREFIX/share/man/man1/slurmctl.1" \
	  "$$DESTDIR$$PREFIX/share/bash-completion/completions/slurmctl" \
	  "$$DESTDIR$$PREFIX/share/fish/vendor_completions.d/slurmctl.fish" "$$DESTDIR$$PREFIX/share/zsh/site-functions/_slurmctl"
	python3 -B docs/pages.py uninstall-man slurmctl "$$DESTDIR$$PREFIX/share/man/man1"
	rm -rf "$$DESTDIR$$SHARE/lib" "$$DESTDIR$$SHARE/libexec" "$$DESTDIR$$SHARE/slurmctl" "$$DESTDIR$$SHARE/VERSION"

# The pages are made from the help of slurmctl and docs/*.rst, and the help in the README from the same help
docs:
	python3 -B docs/pages.py write

readme:
	{ sed '/^<!-- help -->$$/q' README.md; echo '```'; ./slurmctl --help; echo '```'; \
	  sed -n '/^<!-- \/help -->$$/,$$p' README.md; } > README.md.tmp && mv README.md.tmp README.md

test:
	bash tests/run.sh
