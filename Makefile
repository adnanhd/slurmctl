PREFIX ?= $(HOME)/.local
SHARE = $(PREFIX)/share/slurmctl
LIB = $(wildcard lib/*.sh) lib/spec.tsv lib/defaults.toml
LEGACY = $(wildcard libexec/legacy libexec/slurmctl/*.sh lib/common.sh lib/squeue.sh lib/scontrol.sh lib/sacct.sh lib/sreport.sh lib/graphic.sh lib/gpu_monitor.sh)

.PHONY: install uninstall man readme test

install: man/slurmctl.1
	mkdir -p $(SHARE)/lib $(PREFIX)/bin $(PREFIX)/share/man/man1 $(PREFIX)/share/bash-completion/completions \
	  $(PREFIX)/share/fish/vendor_completions.d $(PREFIX)/share/zsh/site-functions
	install -m 755 slurmctl $(SHARE)/slurmctl
	install -m 644 $(LIB) $(SHARE)/lib/
	$(if $(LEGACY),tar cf - $(LEGACY) | tar xf - -C $(SHARE))
	git describe --always --dirty > $(SHARE)/VERSION
	ln -sf $(SHARE)/slurmctl $(PREFIX)/bin/slurmctl
	install -m 644 man/slurmctl.1 $(PREFIX)/share/man/man1/slurmctl.1
	install -m 644 completions/slurmctl.bash $(PREFIX)/share/bash-completion/completions/slurmctl
	install -m 644 completions/slurmctl.fish $(PREFIX)/share/fish/vendor_completions.d/slurmctl.fish
	install -m 644 completions/_slurmctl $(PREFIX)/share/zsh/site-functions/_slurmctl

uninstall:
	rm -f $(PREFIX)/bin/slurmctl $(PREFIX)/share/man/man1/slurmctl.1 \
	  $(PREFIX)/share/bash-completion/completions/slurmctl $(PREFIX)/share/fish/vendor_completions.d/slurmctl.fish \
	  $(PREFIX)/share/zsh/site-functions/_slurmctl
	rm -rf $(SHARE)/lib $(SHARE)/libexec $(SHARE)/slurmctl $(SHARE)/VERSION

# The man page and the help in the README come from lib/spec.tsv and lib/defaults.toml; tests/ checks both.
man:
	SLURMCTL_HOME=. bash -c '. lib/core.sh; man_page man/slurmctl.1.in' > man/slurmctl.1

readme:
	{ sed '/^<!-- help -->$$/q' README.md; echo '```'; ./slurmctl --help; echo '```'; \
	  sed -n '/^<!-- \/help -->$$/,$$p' README.md; } > README.md.tmp && mv README.md.tmp README.md

test:
	bash tests/run.sh
