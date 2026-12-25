#!/usr/bin/env python3
"""Makes the manual of a tool from its help and docs/*.rst, in the one form that all tools share.

    pages.py [--program PATH] write          write man/ and site/TOOL/index.html
    pages.py [--program PATH] check          name each of these files that is not what the sources make
    pages.py [--program PATH] rst PAGE       print one page, such as TOOL-run or TOOL.5, as whole RST
    pages.py install-man TOOL DIR            copy the pages but TOOL.1 into DIR, a man1 folder, and the folders beside it
    pages.py uninstall-man TOOL DIR          delete the pages that install-man wrote

docs/TOOL.rst is TOOL(1), docs/TOOL-VERB.rst TOOL-VERB(1), docs/NAME.N.rst NAME(N). NAME, SYNOPSIS, COMMANDS, OPTIONS and
the kinds of TOOL-list(1) come from --help. In a source `.. shared: output`, `.. shared: input` and `.. shared: exit-status`
stand for a text that all tools have, and `.. links: ALIAS...` names further names of a page. Without --program the tool
is the file TOOL of the repository, the newest TOOL below target/, or TOOL on PATH."""
from __future__ import annotations

import os
import re
import shutil
import subprocess
import sys
import tempfile
import textwrap
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from difflib import get_close_matches
from pathlib import Path
from typing import Tuple

COLUMN = 31  # where the texts of a help begin
WIDTH, DEEPER = 73, 4  # of a usage line on a page of 80 columns, and the indent of what goes on below it
FRONTS = ("tui", "gui")  # pages of programs beside the tool, written whole by hand
BLOCKS = ("Arguments", "Filters", "Options")  # of a help, those that OPTIONS takes over
LAST = ("-C DIR", "-n, --dry-run", "--human-readable", "-h, --help", "-V, --version")  # options of all tools, after those of one
TOOL = ("NAME", "SYNOPSIS", "DESCRIPTION", "TERMS", "COMMANDS", "OPTIONS", "OUTPUT", "EXIT STATUS", "ENVIRONMENT", "FILES", "EXAMPLES", "SEE ALSO")
VERB = ("NAME", "SYNOPSIS", "DESCRIPTION", "OPTIONS", "OUTPUT", "EXIT STATUS", "EXAMPLES", "SEE ALSO")
LIST = ("NAME", "SYNOPSIS", "DESCRIPTION", "KINDS", "OPTIONS", "EXAMPLES", "SEE ALSO")
SETTINGS = ("NAME", "DESCRIPTION", "SETTINGS", "FILES", "EXAMPLES", "SEE ALSO")
MANUALS = {5: "File Formats", 7: "Miscellaneous"}  # the name of a section in the head of its pages
SHARED = {
    "output": r"""
Records go to standard output, one per line, their fields separated by tabs, the id first and - for an empty field. In a
field a backslash, tab, newline and carriage return are written ``\\``, ``\t``, ``\n`` and ``\r``, any other control byte
``\xNN``. On a terminal the records stand in columns under their field names. Messages go to standard error, and an empty
answer prints nothing.
""",
    "input": """
A command that acts takes ids as arguments, else the first field of each line on standard input. With neither it does
nothing.
""",
    "exit-status": """
0
   Success, also for an empty answer
1
   A part failed or a name matched nothing; the rest was done
2
   A wrong command, option, argument or setting
""",
}
# no word broken at a line's end, no line filled up with spaces, one space after a sentence, text five columns in
LEFT = ".ds AD l\n.nr HY 0\n.nh\n.ad l\n.ss 12 0\n.nr IN 5n"
Entry = Tuple[str, str]  # a term of a help and its text


@dataclass
class Help:
    """What a --help says: its usage lines, its sentence, and the entries of each block by the block's title."""

    usage: list[str] = field(default_factory=list)
    sentence: str = ""
    blocks: dict[str, list[Entry]] = field(default_factory=dict)

    def commands(self) -> dict[str, list[Entry]]:
        return {title: entries for title, entries in self.blocks.items() if title.endswith("Commands")}


def entry(line: str) -> Entry:
    """The term and the text of a line of a block; a term alone has its text on the lines below, a text alone goes on."""
    if len(line) - len(line.lstrip()) > 8:
        return "", line.strip()
    left, right = line[:COLUMN], line[COLUMN:]
    is_text = left.endswith("  ") or left.endswith(" ") and not re.match(r"[\[(<|-]|[A-Z][A-Z|:=@/_-]+(\.\.\.|\]|\s|$)", right)
    return (left.strip(), right.strip()) if right and not right.startswith(" ") and is_text else (line.strip(), "")


def parse(text: str, tool: str) -> Help:
    found, sentence, title, part = Help(), [], "", "usage"
    for line in text.splitlines():
        if part == "usage" and (line == tool or line.startswith(f"{tool} ")):
            found.usage.append(line.strip())
        elif part == "usage" and found.usage and line.startswith(" "):
            found.usage[-1] += f" {line.strip()}"
        elif not line.strip():
            part = "sentence" if part == "usage" and found.usage else "blocks" if sentence else part
        elif part == "sentence":
            sentence.append(line.strip())
        elif part == "blocks" and not line.startswith(" "):
            title = line[:-1] if line.endswith(":") else ""
            if title:
                found.blocks[title] = []
        elif part == "blocks" and title:
            term, what = entry(line)
            if not term and found.blocks[title]:
                term, before = found.blocks[title].pop()
                what = f"{before} {what}".strip()
            found.blocks[title].append((term, what))
    found.sentence = " ".join(sentence).rstrip(".")
    if not found.usage or not found.sentence:
        raise ValueError(f"no usage line that begins with {tool}, or no sentence below it")
    return found


def rst(text: str) -> str:
    """TEXT as RST that shows it as it stands."""
    return re.sub(r"([\\*`|_])", r"\\\1", text)


def heading(title: str, line: str = "=") -> str:
    return f"{title}\n{line * len(title)}\n\n"


def words_of(command: str) -> tuple[str, ...]:
    """The words of a command line before its first argument."""
    words = command.split()
    return tuple(words[:next((i for i, word in enumerate(words) if not re.fullmatch(r"[a-z][a-z0-9-]*", word)), len(words))])


def lowered(sentence: str) -> str:
    return sentence if sentence[1:2].isupper() else sentence[:1].lower() + sentence[1:]


def synopsis(line: str, deeper: int = DEEPER) -> str:
    """A usage line as a line block, its command in bold; what does not fit WIDTH goes on below, DEEPER, no [part] and no `-- CMD` broken."""
    name = " ".join(words_of(line))
    parts: list[str] = []
    for word in line[len(name):].split():
        if parts and (parts[-1] == "--" or parts[-1].count("[") > parts[-1].count("]")):
            parts[-1] += f" {word}"
        else:
            parts.append(word)
    lines, at = [f"**{name}**" if name else ""], len(name)
    for part in parts:
        if at and at + 1 + len(part) > WIDTH:
            lines.append(" " * deeper + rst(part))
            at = deeper + len(part)
        else:
            lines[-1] += f" {rst(part)}" if lines[-1] else rst(part)
            at += 1 + len(part)
    return "".join(f"| {text}\n" for text in lines)


def items(entries: list[Entry]) -> str:
    """ENTRIES as a definition list."""
    return "".join(f"``{term}``\n   {rst(what)}\n" for term, what in entries)


def sections(source: str) -> tuple[str, dict[str, str]]:
    """What stands before the first section of an RST source, and the body of each section."""
    parts = re.split(r"^(\S.*)\n=+\n", source, flags=re.M)
    return parts[0], {title: body.strip("\n") for title, body in zip(parts[1::2], parts[2::2])}


def definitions(text: str) -> tuple[dict[str, str], str]:
    """The entries of the definition list that TEXT begins with, and what follows the list."""
    lines, found, i = text.split("\n"), {}, 0
    while i < len(lines):
        if not lines[i].strip():
            i += 1
            continue
        if lines[i].startswith(" ") or not lines[i + 1:i + 2] or not lines[i + 1].startswith(" "):
            break
        end = i + 1
        while end < len(lines) and (not lines[end].strip() or lines[end].startswith(" ")):
            end += 1
        found[lines[i].strip("`* ")] = textwrap.dedent("\n".join(lines[i + 1:end])).strip("\n")
        i = end
    return found, "\n".join(lines[i:])


def composed(name: str, source: str, order: tuple[str, ...], made: dict[str, str]) -> str:
    """The sections of a page in ORDER, in each what is MADE of it before what the source NAME has."""
    _, written = sections(source)
    for title in written:
        if title not in order:
            near = get_close_matches(title, order, 1, 0)[0]
            raise ValueError(f"docs/{name}.rst: no section {title}; the closest is {near}")
    out = ""
    for title in order:
        between = "\n" if title == "SYNOPSIS" else "\n\n"
        body = between.join(part for part in (made.get(title, "").strip("\n"), written.get(title, "")) if part)
        out += heading(title) + body + "\n\n" if body else ""
    return out


class Manual:
    """The manual of the tool of a repository: its helps and its sources, each page by its name as whole RST."""

    def __init__(self, repo: Path, program: str | None = None) -> None:
        self.repo, self.docs = repo, repo / "docs"
        self.tool = main_page(repo)
        self.sources = {path.stem: path.read_text(encoding="utf-8") for path in sorted(self.docs.glob(f"{self.tool}*.rst"))}
        self.run = found(repo, self.tool, program)
        with tempfile.TemporaryDirectory() as folder:
            self.folder = folder
            self.version = " ".join(self.ask("--version").split()[:2])
            self.help = self.read()
            commands = [term for entries in self.help.commands().values() for term, _ in entries]
            self.names = list(dict.fromkeys(words_of(command) for command in commands))
            self.verbs = list(dict.fromkeys(name[0] for name in self.names))
            asked = [(verb,) for verb in self.verbs] + [name for name in self.names if len(name) > 1]
            with ThreadPoolExecutor(4) as pool:
                self.helps = dict(zip(asked, pool.map(lambda words: self.read(*words), asked)))
        date = re.match(r":date: (\d{4}-\d\d-\d\d)\n", self.sources[self.tool])
        if not date:
            raise ValueError(f"docs/{self.tool}.rst does not begin with a line :date: YYYY-MM-DD")
        self.date = date[1]
        self.pages, self.links = self.whole(), self.aliases()

    def ask(self, *words: str) -> str:
        env = {name: f"{self.folder}/{name}" for name in ("SCHLENK_HOME", "SCHLENK_CONFIG_DIR", "SCHLENK_CACHE", "SDMR_CACHE_HOME")}
        done = subprocess.run([*self.run, *words], capture_output=True, text=True, timeout=60, stdin=subprocess.DEVNULL,
                              env={**os.environ, **env, "COLUMNS": "80"})
        if done.returncode or not done.stdout:
            raise ValueError(f"{self.tool} {' '.join(words)} ends with {done.returncode} and says on stderr: {done.stderr.strip()}")
        return done.stdout

    def read(self, *words: str) -> Help:
        try:
            return parse(self.ask(*words, "--help"), self.tool)
        except ValueError as error:
            raise ValueError(f"{' '.join((self.tool, *words, '--help'))}: {error}") from None

    def head(self, name: str, section: int) -> str:
        fields = {"title": name.upper(), "section": section, "date": self.date, "footer": self.version, "header": MANUALS.get(section, "User Commands")}
        return "".join(f":{key}: {value}\n" for key, value in fields.items()) + "\n"

    def whole(self) -> dict[tuple[str, int], str]:
        """Every page by its name and section."""
        pages, wanted = {}, {f"{self.tool}-{verb}" for verb in self.verbs}
        missing = sorted(wanted - set(self.sources))
        if missing:
            raise ValueError(f"docs/ has no {', '.join(f'{name}.rst' for name in missing)}, and the help has these commands")
        for stem, source in self.sources.items():
            name, number = re.fullmatch(r"(.+?)(?:\.([1-8]))?", stem).groups()
            section = int(number or 1)
            if stem == self.tool:
                text = self.overview(source)
            elif stem in wanted:
                text = self.verb(stem.removeprefix(f"{self.tool}-"), source)
            elif not number and name.removeprefix(f"{self.tool}-") not in FRONTS:
                raise ValueError(f"docs/{stem}.rst: the help of {self.tool} has no command {name.removeprefix(f'{self.tool}-')}")
            else:
                text = composed(stem, source, SETTINGS, {}) if stem == f"{self.tool}.5" else re.sub(r"\A(?::\w+:.*\n|\.\. links:.*\n|\n)+", "", source)
            pages[name, section] = self.head(name, section) + self.shared(stem, text).rstrip("\n") + "\n"
        return pages

    def aliases(self) -> dict[str, str]:
        """Each further name of a page, with the page it opens."""
        return {f"{self.tool}-{other}": stem for stem, source in self.sources.items()
                for line in re.findall(r"^\.\. links:(.*)$", source, re.M) for other in line.split()}

    def shared(self, stem: str, text: str) -> str:
        def put_in(match: re.Match[str]) -> str:
            if match[1] not in SHARED:
                raise ValueError(f"docs/{stem}.rst: no shared text {match[1]}; there are {', '.join(SHARED)}")
            return SHARED[match[1]].strip("\n") + "\n"
        return re.sub(r"^\.\. shared: *(\S*) *\n", put_in, text, flags=re.M)

    def overview(self, source: str) -> str:
        """TOOL(1)."""
        made = {"NAME": f"{self.tool} - {lowered(self.help.sentence)}", "SYNOPSIS": "".join(map(synopsis, self.help.usage)),
                "OPTIONS": items([row for block in BLOCKS for row in self.help.blocks.get(block, [])])}
        if self.verbs:
            verb = "run" if "run" in self.verbs else self.verbs[0]
            made["COMMANDS"] = f"``man {self.tool} {verb}`` opens the page of **{verb}**, and so for each command.\n\n"
            for title, entries in self.help.commands().items():
                rows = ""
                for command, what in entries:
                    name = " ".join(words_of(command))
                    rows += f"**{name}**{rst(command[len(name):])}\n   {rst(what)}\n"
                made["COMMANDS"] += heading(title, "-") + ".. container:: commands\n\n" + textwrap.indent(rows, "   ") + "\n"
        return composed(self.tool, source, TOOL, made)

    def verb(self, verb: str, source: str) -> str:
        """TOOL-VERB(1)."""
        stem, own = f"{self.tool}-{verb}", self.helps[verb,]
        kinds = {name[1]: self.helps[name] for name in self.names if name[0] == verb and len(name) > 1}
        helps = ({verb: own} if not kinds or (verb,) in self.names else {}) | kinds  # a list without a kind can stand beside those with one
        usage = dict.fromkeys(line for of in helps.values() for line in of.usage)
        made = {"NAME": f"{stem} - {lowered(own.sentence)}", "SYNOPSIS": "".join(map(synopsis, usage)), "OPTIONS": self.options(helps)}
        if verb != "list" or not kinds:
            return composed(stem, source, VERB, made)
        made["SYNOPSIS"] = synopsis(f"{self.tool} list KIND [OPTION...] [ARG...]")
        before, written = sections(source)
        entries, after = definitions(written.pop("KINDS", ""))
        made["KINDS"] = self.kinds(stem, helps, entries) + after
        return composed(stem, before + "".join(heading(title) + body + "\n\n" for title, body in written.items()), LIST, made)

    def kinds(self, stem: str, helps: dict[str, Help], entries: dict[str, str]) -> str:
        """Every kind of a list below its group: its usage, its sentence, the fields of its records and what ENTRIES add."""
        wrong = [f"no entry for {kind}" for kind in helps if kind not in entries]
        wrong += [f"an entry {kind}, which is no kind of list" for kind in entries if kind not in helps]
        if wrong:
            raise ValueError(f"docs/{stem}.rst: KINDS has {', '.join(wrong)}")
        out = ""
        for title, commands in self.help.commands().items():
            said = {words_of(term)[-1]: what for term, what in commands if words_of(term)[0] == "list"}
            out += heading(title, "-") if said else ""
            for kind, sentence in said.items():
                usage = [line.removeprefix(f"{self.tool} ").removeprefix("" if kind == "list" else "list ") for line in helps[kind].usage]
                fields, _, more = entries[kind].partition("\n\n")
                fields = fields if fields[:1].isupper() else f"Fields: {fields}"
                text = f"{rst(sentence)}.\n\n{fields}\n\n{more}".rstrip("\n")
                body = "".join(synopsis(line, 2 * DEEPER) for line in usage) + "\n" + textwrap.indent(text, "   ")
                out += ".. container:: kind\n\n" + textwrap.indent(body, "   ") + "\n\n"
        return out

    def options(self, helps: dict[str, Help]) -> str:
        """The arguments, the options of HELPS, then those of LAST, each once; one that not every kind takes names those that do."""
        taken: dict[Entry, list[str]] = {}
        for block in BLOCKS:
            for kind, of in helps.items():
                for row in of.blocks.get(block, []):
                    if not re.match(r"(-h|--help|-V|--version)\b", row[0]):
                        taken.setdefault(row, []).append(kind)
        first = {term: at for at, (term, _) in reversed(list(enumerate(taken)))}
        place = {term: at for at, term in enumerate(LAST, 1)}
        rows = sorted(taken.items(), key=lambda row: (place.get(row[0][0], 0), first[row[0][0]]))  # the texts of one option side by side
        return items([(term, what if len(kinds) == len(helps) or term.startswith("-n") else f"{what} ({', '.join(kinds)})")
                      for (term, what), kinds in rows])

    def files(self) -> dict[str, str]:
        """Path below the repository -> content, of every page and of the manual as one HTML page."""
        with ThreadPoolExecutor(4) as pool:
            made = dict(zip((f"man/{name}.{section}" for name, section in self.pages), pool.map(self.man, self.pages.values())))
        for name in made:
            made[name] += "" if name == f"man/{self.tool}.1" else mark(self.tool)
        made |= {f"man/{other}.1": f".so man1/{page}.1\n" + mark(self.tool) for other, page in self.links.items()}
        return {**made, f"site/{self.tool}/index.html": self.html()}

    def man(self, page: str) -> str:
        return self.pandoc(page, "-t", "man", "-V", "pandoc-version=", "-V", f"header-includes={LEFT}")

    def html(self) -> str:
        """TOOL(1) and, below a heading for each, the other pages, those of the further sections last."""
        out = self.pages[self.tool, 1]
        for name, section in sorted(self.pages, key=lambda page: (page[1], page[0])):
            if (name, section) != (self.tool, 1):
                body = self.pages[name, section].split("\n\n", 1)[1]
                out += "\n" + heading(f"{name}({section})") + re.sub(r"^=+$", lambda line: "-" * len(line[0]), re.sub(r"^-+$", lambda line: "~" * len(line[0]), body, flags=re.M), flags=re.M)
        return self.pandoc(out, "-t", "html5", "--template", str(self.docs / "template.html"), "--shift-heading-level-by=1")

    def pandoc(self, source: str, *args: str) -> str:
        done = subprocess.run(["pandoc", "-f", "rst", "-s", "--lua-filter", str(self.docs / "man.lua"), *args], input=source, capture_output=True, text=True)
        if done.returncode or done.stderr:
            raise ValueError(f"pandoc: {done.stderr.strip()}")
        return done.stdout


def main_page(repo: Path) -> str:
    """TOOL, the shortest name of a source in docs/."""
    return min((path.stem for path in (repo / "docs").glob("*.rst")), key=len)


def found(repo: Path, tool: str, program: str | None) -> list[str]:
    """The words that run TOOL."""
    built = [path for path in Path(os.environ.get("CARGO_TARGET_DIR") or repo / "target").glob(f"**/{tool}")
             if path.is_file() and path.parent.name in ("release", "debug")]
    path = (Path(program).resolve() if program else repo / tool if (repo / tool).is_file()
            else max(built, key=lambda path: path.stat().st_mtime) if built else shutil.which(tool))
    if not path or not Path(path).is_file():
        raise ValueError(f"no program {program or tool}; --program PATH names it")
    return [sys.executable, "-B", str(path)] if str(path).endswith(".py") else [str(path)]


def mark(tool: str) -> str:
    """The last line of a page that is made, by which an old one is known."""
    return f'.\\" page of {tool}, made by make docs\n'


def pages_in(folder: Path, tool: str) -> list[Path]:
    """The pages of TOOL in FOLDER that are made, all but TOOL.1."""
    return [page for page in sorted([*folder.glob(f"{tool}-*.[1-8]"), *folder.glob(f"{tool}.[2-8]")])
            if page.is_file() and page.read_bytes().endswith(mark(tool).encode())]


def put(path: Path, text: str) -> None:
    """PATH holds TEXT afterwards, or what it held; nothing else is left beside it."""
    handle, temporary = tempfile.mkstemp(dir=path.parent, prefix=".")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as out:
            out.write(text)
        os.chmod(temporary, path.stat().st_mode & 0o777 if path.exists() else 0o644)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def install_man(repo: Path, tool: str, target: Path) -> None:
    """The made pages in TARGET, a man1 folder, and in the folder of their section beside it; old ones go."""
    pages = {page.name: page for page in pages_in(repo / "man", tool)}
    for name, page in pages.items():
        folder = target.parent / f"man{name[-1]}"
        folder.mkdir(parents=True, exist_ok=True)
        put(folder / name, page.read_text(encoding="utf-8"))
    uninstall_man(tool, target, set(pages))


def uninstall_man(tool: str, target: Path, keep: set[str] = frozenset()) -> None:
    """The pages that install_man wrote, all but those named KEEP, are gone."""
    for folder in (target.parent / f"man{section}" for section in range(1, 9)):
        for old in pages_in(folder, tool) if folder.is_dir() else []:
            if old.name not in keep:
                old.unlink()


def main(argv: list[str]) -> int:
    repo = Path(__file__).resolve().parent.parent
    program = argv[1] if argv[:1] == ["--program"] and len(argv) > 1 else None
    words = argv[2:] if program else argv
    if len(words) == 3 and words[0] in ("install-man", "uninstall-man"):
        install_man(repo, words[1], Path(words[2])) if words[0] == "install-man" else uninstall_man(words[1], Path(words[2]))
        return 0
    if words not in (["write"], ["check"]) and (len(words) != 2 or words[0] != "rst"):
        print(__doc__, file=sys.stderr)
        return 2
    try:
        manual = Manual(repo, program)
        if words[0] == "rst":
            name, number = re.fullmatch(r"(.+?)(?:\.([1-8]))?", words[1]).groups()
            if (name, int(number or 1)) not in manual.pages:
                raise ValueError(f"no page {words[1]}; there are {', '.join(f'{name}.{section}' for name, section in manual.pages)}")
            sys.stdout.write(manual.pages[name, int(number or 1)])
            return 0
        made = manual.files()
    except ValueError as error:
        print(f"pages.py: {error}", file=sys.stderr)
        return 1
    old = [page for page in pages_in(repo / "man", manual.tool) if f"man/{page.name}" not in made]
    if words == ["write"]:
        for page in old:
            page.unlink()
        for name, text in made.items():
            (repo / name).parent.mkdir(parents=True, exist_ok=True)
            (repo / name).write_text(text, encoding="utf-8")
        return 0
    wrong = [name for name, text in made.items() if not (repo / name).is_file() or (repo / name).read_text(encoding="utf-8") != text]
    wrong += [f"man/{page.name}" for page in old]
    for name in wrong:
        print(f"{name} is not what docs/ and the help make; run make docs", file=sys.stderr)
    return 1 if wrong else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
