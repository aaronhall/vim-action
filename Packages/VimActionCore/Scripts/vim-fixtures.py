#!/usr/bin/env python3
"""Runs the planner's test cases through real Vim and writes what Vim did as fixtures.

    Scripts/vim-fixtures.py                 rewrite the committed fixtures and character classes
    Scripts/vim-fixtures.py --fuzz 20000 --seed 1 --out /tmp/fuzz
                                            random cases, to test with
                                            VIM_PLANNER_FIXTURES=/tmp/fuzz swift test

Vim is /usr/bin/vim with no config (-u NONE -i NONE -N). The output depends on this script and on
that Vim, which comes with macOS: the committed files are from Vim 9.1, patches 1-1752. With the
same one, running the script again reproduces them. After a macOS update, a changed file may be
Vim's doing; the word-class table names the version it came from.

A text is Vim's buffer lines joined with "\\n", with no newline after the last line. Offsets are
in UTF-16 units. A caret at the end of a line stands for Vim's cursor on the line's last character.
"""

import argparse
import json
import os
import random
import re
import subprocess
import tempfile

# Where the planner differs from Vim on purpose. This is the one list of those differences.
DEVIATIONS = {
    "Y": "Y yanks to the end of the line, as y$ does (Neovim's default), not the whole line. "
    "yy already does that, and Y then matches D and C.",
    "absolute-count": "A count before G or gg is dropped instead of naming a line: line numbers "
    "are not part of the vocabulary (docs/KEYBINDINGS.md).",
    "empty-register": "An empty selection is never cut or copied, so the clipboard keeps what it "
    "had where Vim would empty its register, or put an empty line in it. Some apps cut the whole "
    "line when nothing is selected.",
    "register-newline": "Changing lines, and cutting or copying the last line, leave the final "
    "newline off the clipboard. A change keeps the line to type on, so its newline is never cut, "
    "and the last line has none to take along. The plan says the content is whole lines, so it "
    "still pastes as lines.",
    "columns": "j and k count columns in characters, not screen cells: apps don't lay text out in "
    "a terminal grid. Vim differs after wide characters and tabs.",
    "characters": "A character is what the user sees as one (a grapheme cluster), so an emoji "
    "made of several code points is never split. Vim steps through some of them.",
    "line-breaks": "CR LF, CR, U+2028 and U+2029 end a line too, as apps treat them.",
    "cancelled-operator": "An operator Vim cancels, such as d9b with too few words before the "
    "cursor, leaves the cursor where it was; Vim moves it as far as the motion got. The planner "
    "reports nothing to do, which promises that nothing changed, so that c never goes on to type.",
    "continued-strings": "When looking for brackets, a backslash at the end of a line carries a "
    "quoted string on to the next line, as in Vim. But where that line or the next has an odd "
    "number of quotes, Vim sometimes pairs different brackets, so i( and its like can take more "
    "or less there. Its choice depends on where on the line the search began, in ways a user "
    "couldn't predict, for the sake of line continuation in C source.",
}

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FIXTURES = os.path.join(ROOT, "Tests", "VimPlannerTests", "Fixtures")
CLASSES = os.path.join(ROOT, "Sources", "VimPlanner", "VimCharacterClasses.swift")
MARKER = "\u2038"
UNTOUCHED = "\u0001untouched"

RUNNER = r"""
set encoding=utf-8
let s:out = []
for s:case in json_decode(join(readfile($CASES, 'b'), "\n"))
  enew!
  call setline(1, split(s:case.input, "\n", 1))
  call cursor(s:case.line, s:case.col)
  if has_key(s:case, 'curswant')
    call winrestview({'curswant': s:case.curswant})
  endif
  if has_key(s:case, 'register')
    call setreg('"', s:case.register, s:case.lines ? 'V' : 'v')
  else
    call setreg('"', s:case.untouched, 'v')
  endif
  delmarks z
  " A command Vim refuses drops the rest of what was typed: the marker or the mark.
  try
    exe "normal! " . s:case.keys . (s:case.insert ? s:case.marker : "mz")
  catch
  endtry
  let s:after = join(getline(1, '$'), "\n")
  let s:ran = s:case.insert ? stridx(s:after, s:case.marker) >= 0 : line("'z") > 0
  let s:byte = col('.') - 1
  for s:line in getline(1, line('.') - 1)
    let s:byte += len(s:line) + 1
  endfor
  call add(s:out, json_encode({'ran': s:ran, 'text': s:after, 'byte': s:byte,
        \ 'register': getreg('"'), 'type': getregtype('"'), 'curswant': winsaveview().curswant}))
endfor
call writefile(s:out, $RESULTS)
qa!
"""

CLASSES_SCRIPT = r"""
set encoding=utf-8
let s:patches = matchstr(execute('version'), 'Included patches: \zs[0-9, -]*')
let s:out = [printf('%d.%d, patches %s', v:version / 100, v:version % 100, s:patches)]
let s:previous = -1
for s:code in range(1, 0x10FFFF)
  if s:code >= 0xD800 && s:code <= 0xDFFF
    continue
  endif
  let s:class = charclass(nr2char(s:code))
  if s:class != s:previous
    call add(s:out, printf('%X %d', s:code, s:class))
    let s:previous = s:class
  endif
endfor
call writefile(s:out, $RESULTS)
qa!
"""


def run_vim(script, directory, cases=None):
    runner = os.path.join(directory, "runner.vim")
    results = os.path.join(directory, "results")
    with open(runner, "w", encoding="utf-8") as f:
        f.write(script)
    env = {"PATH": "/usr/bin:/bin", "HOME": directory, "LANG": "en_US.UTF-8", "RESULTS": results}
    if cases is not None:
        env["CASES"] = os.path.join(directory, "cases.json")
        with open(env["CASES"], "w", encoding="utf-8") as f:
            json.dump(cases, f, ensure_ascii=False)
    subprocess.run(
        ["/usr/bin/vim", "-u", "NONE", "-i", "NONE", "-N", "-es", "-S", runner],
        cwd=directory, env=env, stdin=subprocess.DEVNULL, check=True, timeout=600)
    with open(results, encoding="utf-8", newline="") as f:
        return f.read().rstrip("\n").split("\n")


def units(text):
    return len(text.encode("utf-16-le")) // 2


def split_at(text, offset):
    """The text before and after a UTF-16 offset."""
    head = text.encode("utf-16-le")[: offset * 2].decode("utf-16-le")
    return head, text[len(head):]


def vim_position(text, caret):
    """Vim's line and byte column for a caret."""
    head, _ = split_at(text, caret)
    line = head.count("\n")
    content = text.split("\n")[line]
    index = len(head) - (head.rfind("\n") + 1)
    if index >= len(content):
        index = max(len(content) - 1, 0)
    return line + 1, len(content[:index].encode()) + 1


def caret_of(text, byte):
    return units(text.encode()[:byte].decode())


def case(text, at, keys, vim=None, deviation=None, clipboard=None, column=None):
    result = {"input": text, "at": at, "keys": keys}
    if vim is not None:
        result["vim"] = vim
        result["deviation"] = deviation
    if clipboard is not None:
        result["clipboard"], result["linewise"] = clipboard
    if column is not None:
        result["column"] = column
    return result


def oracle(keys):
    """What to type into Vim for keys where the planner differs from it on purpose."""
    if keys.endswith("Y"):
        return keys[:-1] + "y$", "Y"
    absolute = re.match(r"^(\d+)([dcy]?)(G|gg)$", keys)
    if absolute:
        return absolute.group(2) + absolute.group(3), "absolute-count"
    return None, None


def make(text, at, keys, **kwargs):
    vim, deviation = oracle(keys)
    return case(text, at, keys, vim=vim, deviation=deviation, **kwargs)


def run(cases, directory):
    """Each case with what Vim did, as the fixtures record it."""
    requests = []
    for c in cases:
        keys = c.get("vim", c["keys"])
        line, col = vim_position(c["input"], c["at"])
        request = {
            "input": c["input"], "line": line, "col": col, "keys": keys,
            "insert": bool(re.match(r"^\d*[cCsSaAIoO]", keys)),
            "marker": MARKER, "untouched": UNTOUCHED,
        }
        if "clipboard" in c:
            request["register"] = c["clipboard"]
            request["lines"] = c["linewise"]
        if "column" in c:
            request["curswant"] = 2147483647 if c["column"] == "end" else c["column"]
        requests.append(request)

    lines = run_vim(RUNNER, directory, requests)
    assert len(lines) == len(cases), (len(lines), len(cases))
    results = []
    for c, request, line in zip(cases, requests, lines):
        vim = json.loads(line)
        text = vim["text"]
        byte = vim["byte"]
        if request["insert"] and vim["ran"]:
            byte = text.encode().index(MARKER.encode())
            text = text.replace(MARKER, "", 1)
        at = caret_of(text, byte)

        result = {"at": c["at"], "keys": c["keys"]}
        for key in ("vim", "deviation", "clipboard", "linewise", "column"):
            if key in c:
                result[key] = c[key]
        if text != c["input"]:
            result["text"] = text
        result["to"] = at
        # A motion that fails after moving still counts. An operator that fails changed nothing.
        if not vim["ran"] and text == c["input"]:
            operator = re.match(r"^\d*[dcy]", request["keys"])
            if operator or vim_position(text, at) == vim_position(text, c["at"]):
                result["refused"] = True
                del result["to"]
        # Pasting only reads the register.
        if "clipboard" not in c and vim["register"] != UNTOUCHED:
            result["register"] = vim["register"]
            if vim["type"] == "V":
                result["lines"] = True
        if c["keys"].lstrip("0123456789") in ("j", "k", "$"):
            result["wants"] = "end" if vim["curswant"] >= 2147483647 else vim["curswant"]
        results.append(result)
    return results


def write(path, cases, results):
    """One line per case, grouped by input text."""
    groups = {}
    for c, result in zip(cases, results):
        groups.setdefault(c["input"], []).append(result)
    dump = lambda value: json.dumps(value, ensure_ascii=False, separators=(",", ":"))
    with open(path, "w", encoding="utf-8") as f:
        f.write("[\n")
        for index, (text, group) in enumerate(groups.items()):
            f.write('{"input":%s,"cases":[\n' % dump(text))
            f.write(",\n".join(dump(result) for result in group))
            f.write("\n]}%s\n" % ("," if index < len(groups) - 1 else ""))
        f.write("]\n")


# MARK: - Cases

def carets(text):
    """Every caret position between two characters, with combining marks kept on their letters."""
    offsets = [0]
    offset = 0
    for index, character in enumerate(text):
        offset += units(character)
        following = text[index + 1] if index + 1 < len(text) else ""
        if following and "\u0300" <= following <= "\u036f":
            continue
        offsets.append(offset)
    return offsets


def everywhere(texts, keys, **kwargs):
    return [make(text, at, k, **kwargs) for text in texts for at in carets(text) for k in keys]


# Words, punctuation, an indented line, an empty one, a line of blanks, and a short last line.
PLAIN = "ab.cd  ef\n\n  gh, i \n   \nj"
SHORT = ["", "x", "\n", "  ", "ab\n", "\n\n  a"]
# Accents (precomposed and not), single code point emoji, and three scripts.
UNICODE = "héllo 👍 wörld\ne\u0301x a\u00a0b\n日本語のテキスト です。\n한국어 👍👍x"

MOTIONS = ["h", "l", "w", "b", "e", "0", "^", "$", "gg", "G"]
VERTICAL = ["j", "k"]
MOVES = MOTIONS + VERTICAL + ["a", "I", "A"]
COUNTED_MOVES = ["3h", "3l", "2w", "3b", "2e", "2j", "2k", "2$", "3^", "2G", "2gg",
                 "99h", "99l", "99j", "99k", "99w", "99b", "99e", "99$"]


def motion_cases():
    cases = everywhere([PLAIN] + SHORT, MOVES)
    cases += everywhere([PLAIN], COUNTED_MOVES)
    cases += [make("", 0, k) for k in COUNTED_MOVES]
    # The column j and k aim for, kept while passing shorter lines.
    ragged = "abcdefgh\nab\n\n  abcdef\nabcd"
    for at in carets(ragged):
        for column in [0, 3, 6, "end"]:
            cases += [make(ragged, at, k, column=column) for k in ["j", "k", "2j"]]
    cases += everywhere([UNICODE], [k for k in MOTIONS + ["a", "I", "A", "2w", "2e"]])
    # Vertical movement over narrow characters only (see the "columns" deviation).
    cases += everywhere(["héllo wörld\ne\u0301e\u0301 x\nàb"], VERTICAL)
    return cases


OPERATORS = ["d", "c", "y"]
OPERATOR_MOTIONS = ["w", "b", "e", "h", "l", "0", "^", "$", "j", "k", "gg", "G"]
# x, s, the line-end shorthands and the doubled keys.
EDITS = [op + motion for op in OPERATORS for motion in OPERATOR_MOTIONS]
EDITS += ["x", "s", "S", "D", "C", "Y", "dd", "cc", "yy"]
COUNTED_EDITS = [
    "d2w", "2dw", "2d2w", "c2w", "y2w", "d2e", "c3e", "d2b", "3x", "2s", "2S", "d3l", "d3h", "d2$",
    "2dd", "3yy", "2cc", "dj", "d2j", "y2k", "c2j",
    "99x", "99s", "99S", "99dd", "99cc", "99yy", "99G", "d99G", "y99gg",
]
# A count past the end, with every operator and motion that takes one.
COUNTED_EDITS += [op + "99" + motion for op in OPERATORS
                  for motion in ["w", "b", "e", "h", "l", "$", "j", "k"]]
# Where a delete over several lines does or doesn't become a delete of whole lines.
LINE_SPANS = ["foo\n\n  bar\nbaz", "  foo\nbar  \n  \nq", "a b  \n\n\n c d", "x\ny", "  \n  "]
SPANNING = ["dw", "d2w", "d3w", "de", "d2e", "db", "d2b", "cw", "c2w", "ce", "cb", "yw", "y2w", "ye",
            "yb", "d$", "d2$", "dd", "cc", "yy"]


def operator_cases():
    cases = everywhere([PLAIN] + SHORT, EDITS)
    # Counts on an operator put G and gg out of the vocabulary: drop those the engine won't take.
    cases += everywhere([PLAIN], [k for k in COUNTED_EDITS if not re.search(r"G|gg", k)])
    cases += everywhere(["", "abc"], [k for k in COUNTED_EDITS if not re.search(r"G|gg", k)])
    cases += everywhere(LINE_SPANS, SPANNING)
    cases += everywhere([UNICODE], ["dw", "cw", "yw", "de", "db", "x", "d$", "dd", "yy"])
    return cases


WORD_TEXTS = ["foo  bar.baz \n  qux\n\n  \nz", "  a_b, c!!  \nd", "x y ", ""]
WORD_OBJECTS = [op + scope + "w" for op in OPERATORS for scope in "ia"]

# Cursor inside, on and outside; none present; unbalanced; nested or side by side. Q is the quote.
QUOTE_TEXTS = ["say Qhi youQ now", "a QbQ c QdQ  e", "QQ x Q Q", "no quotes", "lone Q here",
               "a Qb\\Qc Q d\\Q Q", "Qa\nbQ c Q\n\nQx QQ", ""]
# O and C are the brackets.
PAIR_TEXTS = ["x Oa bC y", "OaObCcC d", "OCz O C", "no pair", "a O b", "a C b Oc", "OObCCC",
              "f O\n  a\n  OC\nC z", "x\n  O\n    a\n  C", "O\nC", "O\n\n  C", "Oab\n  cdC",
              "O\n a C\nb O c\nC", "a QOQ OCbC d\nOQ CQ c", "a\\OC OxC \\C", "",
              # A closing bracket in a character literal; a quote in one, which opens no string; an odd
              # number of quotes, which then don't count; and an escaped backslash, which doesn't
              # escape the bracket after it.
              "Oa 'C' bC", "Oa 'Q' QCQ bC", "Oa Q C bC", r"Oa \\C bC",
              # A backslash that carries a string on to the next line, for a search that starts outside a
              # string and one that starts inside.
              "Oa Qb\\\nc C d Q eC", "QOQ\\\n  CQ"]


def scopes(op, keys):
    return [op + scope + key for scope in "ia" for key in keys]


def text_object_cases():
    cases = everywhere(WORD_TEXTS, WORD_OBJECTS)
    for quote in ['"', "'", "`"]:
        texts = [t.replace("Q", quote) for t in QUOTE_TEXTS]
        cases += everywhere(texts, scopes("d", [quote]))
        cases += everywhere(texts[:4], scopes("c", [quote]) + scopes("y", [quote]))
        # Empty lines, the first and last line and the empty document, for c and y too.
        cases += everywhere(texts[-2:], scopes("c", [quote]) + scopes("y", [quote]))
        # A string of one kind inside one of another.
        nested = "a Qx Ry zR wQ b\nRm Qn oQ pR".replace("Q", quote)
        for other in [q for q in ['"', "'", "`"] if q != quote]:
            cases += everywhere([nested.replace("R", other)], scopes("d", [quote]))
    for opening, closing, others in [("(", ")", [")", "b"]), ("[", "]", ["]"]),
                                     ("{", "}", ["}", "B"]), ("<", ">", [">"])]:
        texts = [t.replace("O", opening).replace("C", closing).replace("Q", '"') for t in PAIR_TEXTS]
        cases += everywhere(texts, scopes("d", [opening]))
        if opening in "({":
            cases += everywhere(texts, scopes("c", [opening]) + scopes("y", [opening]))
        else:
            cases += everywhere(texts[:2] + texts[7:9], scopes("c", [opening]) + scopes("y", [opening]))
        # Words inside, an empty line between, and the empty document.
        words = "ab Ocd efC gh\n\nij Okl\n  mnC".replace("O", opening).replace("C", closing)
        cases += everywhere([words, ""], scopes("d", [opening]) + scopes("c", [opening])
                            + scopes("y", [opening]))
        # The closing bracket and the letter mean the same.
        cases += everywhere(texts[:1], scopes("d", others))
    # A count past the end has no meaning here: the engine takes none with a text object.
    cases += everywhere([UNICODE, "(héllo 👍) \"日本語 テキスト\" [한국어]"],
                        ["diw", "daw", "di\"", "da\"", "di(", "da(", "di[", "ci]"])
    return cases


# What p and P paste: (text, whether it is whole lines).
CLIPBOARDS = [("XY", False), ("1\n2", False), ("\nZ", False), ("é👍", False),
              ("L\n", True), ("  L1\nL2\n", True), ("\n", True), ("    \n", True),
              # Whole lines with no newline at the end, as cutting the last line leaves them.
              ("L", True), ("  a\nb", True)]
PASTE_TEXTS = ["ab c\n\n  de", "", "x\n", "  \nq"]


def insertion_cases():
    cases = everywhere([PLAIN, UNICODE] + SHORT, ["o", "O"])
    for clipboard in CLIPBOARDS:
        cases += everywhere(PASTE_TEXTS, ["p", "P", "3p", "2P"], clipboard=clipboard)
        cases += [make(text, at, k, clipboard=clipboard)
                  for text, at in [("ab c\n\n  de", 1), ("", 0)] for k in ["99p", "99P"]]
    cases += everywhere([UNICODE], ["p", "P"], clipboard=("é👍", False))
    return cases


GROUPS = {
    "motions": motion_cases,
    "operators": operator_cases,
    "text-objects": text_object_cases,
    "insertion": insertion_cases,
}


# MARK: - Random cases

ALPHABET = ["a", "b", "é", " ", " ", "\t", ".", ",", "_", "\n", "\n", '"', "'", "`", "\\",
            "(", ")", "[", "]", "{", "}", "<", ">", "👍", "日", "の"]


def random_text(rng):
    alphabet = ALPHABET if rng.random() < 0.5 else rng.sample(ALPHABET, 5) + ["\n", " "]
    text = "".join(rng.choice(alphabet) for _ in range(rng.randrange(0, 24)))
    # No line ends in a backslash: see the "continued-strings" deviation.
    return re.sub(r"\\+(?=\n|$)", "", text)


def random_keys(rng, text):
    count = rng.choice(["", "", "", "2", "3", "9"])
    ascii_only = all(ord(c) < 128 and c != "\t" for c in text)
    moves = [k for k in MOVES if ascii_only or k not in VERTICAL]
    # Vertical operators take whole lines, so columns don't matter to them. yk is the exception.
    edits = [k for k in EDITS if ascii_only or k != "yk"]
    kind = rng.random()
    if kind < 0.45:
        return rng.choice(OPERATORS) + rng.choice("ia") + rng.choice("w\"'`([{<")
    if kind < 0.65:
        key = rng.choice(moves)
        # A 0 after a count is one more digit of it, and the engine drops the count of a, I and A.
        return key if key in ("0", "a", "I", "A") else count + key
    key = rng.choice(edits)
    # The engine takes no count with D, C and Y, nor with G and gg after an operator.
    if key in ("D", "C", "Y") or re.search(r"G|gg", key):
        return key
    if len(key) == 2 and key[1] != "0" and rng.random() < 0.3:
        return count + key[0] + rng.choice(["2", "3"]) + key[1]
    return count + key


def fuzz_cases(number, seed):
    rng = random.Random(seed)
    cases = []
    while len(cases) < number:
        text = random_text(rng)
        at = rng.choice(carets(text))
        if rng.random() < 0.15:
            keys = rng.choice(["", "", "2", "3"]) + rng.choice("pP")
            linewise = rng.random() < 0.5
            content = random_text(rng) or "a"
            cases.append(make(text, at, keys, clipboard=(content, linewise)))
        elif rng.random() < 0.05:
            cases.append(make(text, at, rng.choice("oO")))
        else:
            cases.append(make(text, at, random_keys(rng, text)))
    return cases


# MARK: - Output

def write_classes(directory):
    version, *lines = run_vim(CLASSES_SCRIPT, directory)
    ranges = [line.split() for line in lines]
    with open(CLASSES, "w", encoding="utf-8") as f:
        f.write("// Generated by Scripts/vim-fixtures.py from Vim's charclass(). Don't edit.\n")
        f.write(f"// Vim {version}.\n\n")
        f.write("/// Which characters make up one word in Vim: the class of each range of code points,\n")
        f.write("/// from its first one up to the next range.\n")
        f.write("enum VimCharacterClasses {\n")
        f.write("    static func wordClass(of character: Character) -> Int {\n")
        f.write("        guard let code = character.unicodeScalars.first?.value else { return 0 }\n")
        f.write("        var low = 0\n        var high = ranges.count - 1\n")
        f.write("        while low < high {\n")
        f.write("            let middle = (low + high + 1) / 2\n")
        f.write("            if ranges[middle].first <= code { low = middle } else { high = middle - 1 }\n")
        f.write("        }\n        return ranges[low].wordClass\n    }\n\n")
        f.write("    private static let ranges: [(first: UInt32, wordClass: Int)] = [\n")
        entries = ["(0x%s, %s)" % (first, word_class) for first, word_class in ranges]
        for index in range(0, len(entries), 6):
            f.write("        " + ", ".join(entries[index:index + 6]) + ",\n")
        f.write("    ]\n}\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--fuzz", type=int, metavar="NUMBER", help="random cases instead")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--out", help="where to write random cases")
    args = parser.parse_args()
    if bool(args.fuzz) != bool(args.out):
        parser.error("--fuzz and --out go together")

    with tempfile.TemporaryDirectory() as directory:
        if args.fuzz:
            groups = {"fuzz": fuzz_cases(args.fuzz, args.seed)}
            out = args.out
        else:
            write_classes(directory)
            groups = {name: build() for name, build in GROUPS.items()}
            out = FIXTURES
        os.makedirs(out, exist_ok=True)
        for name, cases in groups.items():
            write(os.path.join(out, name + ".json"), cases, run(cases, directory))
            print(f"{name}: {len(cases)} cases")


if __name__ == "__main__":
    main()
