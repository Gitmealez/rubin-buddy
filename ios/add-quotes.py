#!/usr/bin/env python3
# Fill in your quotes from their sources, then put them on the phone:
#
#   python3 ios/add-quotes.py              (fill, then run install.sh)
#   python3 ios/add-quotes.py --no-install (fill only)
#
# In ios/my-quotes.txt a line starting with "#@" is a quote still waiting for
# its words. Instead of the words it carries the first few and the last few,
# with " … " between them:
#
#   #@ The first words … the last words. | who | where | link
#
# This opens the link, finds the passage that starts with the first words and
# ends with the last ones, and rewrites the line with the passage in full and
# without the "#@", so the app picks it up. Lines it can't fill are left as
# they were, and it says which. Run it again any time; filled lines are left
# alone. Nothing here leaves your Mac except the page requests themselves.

import html
import os
import re
import subprocess
import sys
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
QUOTES = os.path.join(HERE, "my-quotes.txt")
LONG = 120  # past this a quote gets small on the small widget

QUOTE_MARKS = str.maketrans({"’": "'", "‘": "'", "“": '"', "”": '"', " ": " "})


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (rick-add-quotes)"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return response.read().decode("utf-8", "replace")


def texts(raw):
    """The page as plain text: first without scripts, then with them (some
    pages only carry their words inside a script's JSON), then the page's
    descriptions (posts and tweets often keep their words only there)."""
    def clean(s):
        s = re.sub(r"(?i)<br\s*/?>|</p>", " ", s)
        s = html.unescape(re.sub(r"<[^>]+>", " ", s)).translate(QUOTE_MARKS)
        s = s.replace(" -- ", " — ")  # an old page's typed dash
        return re.sub(r"\s+", " ", s).strip()
    yield clean(re.sub(r"(?is)<(script|style|noscript)\b[^>]*>.*?</\1>", " ", raw))
    unescaped = re.sub(r"\\u([0-9a-fA-F]{4})", lambda m: chr(int(m.group(1), 16)), raw)
    yield clean(unescaped.replace('\\"', '"').replace("\\n", " "))
    yield clean(" ".join(re.findall(r'(?i)<meta[^>]+content="([^"]*)"', raw)))


def find(text, first, last):
    lower = text.lower()
    start = lower.find(first.lower())
    while start != -1:
        end = lower.find(last.lower(), start + len(first))
        if end == -1:  # the last words overlap the first
            end = lower.find(last.lower(), start)
        if end != -1 and end - start < 600:
            words = text[start:end + len(last)].strip(" \"'")
            if not words.endswith((".", "!", "?", "…")):
                words += "."  # a passage cut mid-sentence still ends like one
            return words[:1].upper() + words[1:]
        start = lower.find(first.lower(), start + 1)
    return None


def fill(line, pages):
    fields = [f.strip() for f in line[2:].split("|")]
    # Typed in TextEdit or Notes: curly quotes, "..." and "--" match too.
    marker = fields[0].translate(QUOTE_MARKS).replace(" ... ", " … ").replace(" -- ", " — ")
    if len(fields) < 4 or " … " not in marker:
        return None, "needs: first words … last words | who | where | link"
    first, last = (s.strip() for s in marker.split(" … ", 1))
    link = fields[3]
    try:
        if link not in pages:
            pages[link] = fetch(link)
    except Exception as error:
        return None, f"couldn't open the link ({error})"
    for text in texts(pages[link]):
        words = find(text, first, last)
        if words:
            if "|" in words:
                return None, "the passage contains a |"
            return " | ".join([words] + fields[1:]), None
    return None, "the words weren't on the page"


def main():
    if not os.path.exists(QUOTES):
        sys.exit("No ios/my-quotes.txt yet. Run sh ios/install.sh once to create it.")
    lines = open(QUOTES, encoding="utf-8").read().split("\n")
    pages, filled, missed = {}, 0, []
    for i, line in enumerate(lines):
        if not line.startswith("#@"):
            continue
        new, problem = fill(line, pages)
        fields = [f.strip() for f in line[2:].split("|")]
        label = " — ".join(fields[1:3]) if len(fields) > 2 else line
        if new:
            lines[i] = new
            filled += 1
            words = new.split(" | ")[0]
            note = f"  (long: {len(words)} characters)" if len(words) > LONG else ""
            print(f"filled  {label}{note}")
        else:
            missed.append(f"{label}: {problem}")
    open(QUOTES, "w", encoding="utf-8").write("\n".join(lines))
    for miss in missed:
        print(f"missed  {miss}")
    total = sum(1 for l in lines if l.strip() and not l.startswith("#") and "|" in l)
    print(f"\n{filled} filled now, {len(missed)} still waiting; {total} of your quotes in all.")
    by_hand = sum(1 for l in lines if l.startswith("# PASTE THE WORDS"))
    if by_hand:
        print(f"{by_hand} more to copy by hand (the PASTE THE WORDS lines: videos, books, PDFs).")
    if "--no-install" not in sys.argv:
        print("Putting them on your phone…")
        sys.exit(subprocess.call(["sh", os.path.join(HERE, "install.sh")]))


if __name__ == "__main__":
    main()
