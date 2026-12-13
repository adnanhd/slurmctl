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
	install -m 644 completions/slurmctl.bash "$$PREFIX/share/bash-completion/completions/slurmctl"
	install -m 644 completions/slurmctl.fish "$$PREFIX/share/fish/vendor_completions.d/slurmctl.fish"
	install -m 644 completions/_slurmctl "$$PREFIX/share/zsh/site-functions/_slurmctl"

uninstall:
	rm -f "$$PREFIX/bin/slurmctl" "$$PREFIX/share/man/man1/slurmctl.1" \
	  "$$PREFIX/share/bash-completion/completions/slurmctl" "$$PREFIX/share/fish/vendor_completions.d/slurmctl.fish" \
	  "$$PREFIX/share/zsh/site-functions/_slurmctl"
	rm -rf "$$SHARE/lib" "$$SHARE/libexec" "$$SHARE/slurmctl" "$$SHARE/VERSION"

# docs/slurmctl.rst takes its commands, options and settings from lib/spec.tsv and lib/defaults.toml; pandoc renders
# man/slurmctl.1 and site/slurmctl/index.html from the page. The help in the README comes from the spec too; tests/ checks all.
docs:
	SLURMCTL_HOME=. bash -c '. lib/core.sh; rst_page docs/slurmctl.rst' > docs/.slurmctl.rst.new
	mv docs/.slurmctl.rst.new docs/slurmctl.rst
	mkdir -p site/slurmctl
	pandoc -f rst -s -t man -V pandoc-version= --lua-filter docs/man.lua docs/slurmctl.rst -o man/slurmctl.1
	pandoc -f rst -s -t html5 --template docs/template.html --shift-heading-level-by=1 docs/slurmctl.rst -o site/slurmctl/index.html

readme:
	{ sed '/^<!-- help -->$$/q' README.md; echo '```'; ./slurmctl --help; echo '```'; \
	  sed -n '/^<!-- \/help -->$$/,$$p' README.md; } > README.md.tmp && mv README.md.tmp README.md

test:
	bash tests/run.sh
