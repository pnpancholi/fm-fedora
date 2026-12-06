#!/usr/bin/env python3
"""links.py — pull link tags out of an HTML page.

Two kinds are needed by the web-app installer:

  manifest  the site's web app manifest (<link rel="manifest">)
  icons     the site's icons (<link rel="apple-touch-icon">, <link rel="icon">)

    python3 links.py --base-url <url> --kind manifest
    python3 links.py --base-url <url> --kind icons

The manifest query prints the absolute URL of the manifest, or nothing when
the page advertises none. The icons query prints one line per icon, best
first, as three tab-separated fields:

    <url>\t<type>\t<sizes>

"Best first" means the apple-touch-icon (usually the largest image a site
offers) ahead of the plain icons, and the plain icons in descending order of
the size they declare.

Stdlib only, on purpose: it runs during the install, where a missing
interpreter should not be the reason a web app fails to appear.
"""

import argparse
import sys
from html.parser import HTMLParser
from urllib.parse import urljoin


class LinkParser(HTMLParser):
    """Collects the href, type and sizes of every <link> tag."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.links = []

    def handle_starttag(self, tag, attrs):
        if tag.lower() != "link":
            return
        # HTMLParser lower-cases attribute names for us.
        values = {key.lower(): (value or "") for key, value in attrs}
        href = values.get("href", "").strip()
        if not href:
            return
        self.links.append(
            {
                "rel": values.get("rel", "").lower().split(),
                "href": href,
                "type": values.get("type", "").strip(),
                "sizes": values.get("sizes", "").strip(),
            }
        )

    # <link ... /> — HTMLParser routes these through handle_startendtag,
    # which calls handle_starttag anyway. Kept explicit for clarity.


def max_dimension(sizes):
    """The largest edge a sizes attribute declares, or 0 when it does not."""
    best = 0
    for part in sizes.replace(",", " ").split():
        if "x" not in part:
            continue
        try:
            edge = int(part.split("x")[0])
        except ValueError:
            continue
        best = max(best, edge)
    return best


def icons_in_order(links, base_url):
    """The icon links, best first."""
    apple = []
    plain = []
    for link in links:
        rel = link["rel"]
        if "apple-touch-icon" in rel:
            apple.append(link)
        elif "icon" in rel:
            plain.append(link)

    apple.sort(key=lambda link: max_dimension(link["sizes"]), reverse=True)
    plain.sort(key=lambda link: max_dimension(link["sizes"]), reverse=True)

    for link in apple + plain:
        yield urljoin(base_url, link["href"]), link["type"], link["sizes"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--base-url",
        required=True,
        help="URL the document was fetched from; relative hrefs resolve against it",
    )
    parser.add_argument(
        "--kind",
        required=True,
        choices=("manifest", "icons"),
        help="which links to look for",
    )
    args = parser.parse_args()

    html = sys.stdin.read()

    collector = LinkParser()
    try:
        collector.feed(html)
        collector.close()
    except Exception:
        # A malformed document is not a reason to fail: we simply report no
        # manifest and let the caller fall back to probing well-known paths.
        pass

    if args.kind == "manifest":
        for link in collector.links:
            if "manifest" in link["rel"]:
                print(urljoin(args.base_url, link["href"]))
                return 0
        return 1

    for url, icon_type, sizes in icons_in_order(collector.links, args.base_url):
        print(f"{url}\t{icon_type}\t{sizes}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
