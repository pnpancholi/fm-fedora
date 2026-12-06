#!/usr/bin/env python3
"""webapp-manifest.py — find a site's web-app manifest.

PWAsForFirefox installs a web app from the site's web app manifest, but
sites do not advertise that URL in any consistent place. This helper reads an
HTML document on stdin and prints the absolute URL of the manifest it
advertises, or nothing when it advertises none.

    curl -fsSL "$url" | python3 webapp-manifest.py --base-url "$url"

Stdlib only, on purpose: it runs during the install, where a missing
interpreter should not be the reason a web app fails to appear.

The parser is deliberately forgiving — `rel` may carry extra tokens, the
attribute order may vary, and the value may be single-quoted, double-quoted
or unquoted:

    <link rel="manifest" href="/manifest.json">
    <link href='/manifest.webmanifest' rel='manifest'>
    <link rel=manifest href=manifest.json>
"""

import argparse
import sys
from html.parser import HTMLParser
from urllib.parse import urljoin


class ManifestLinkParser(HTMLParser):
    """Collects the href of every <link> whose rel contains 'manifest'."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.hrefs = []

    def handle_starttag(self, tag, attrs):
        if tag.lower() != "link":
            return
        # HTMLParser lower-cases attribute names for us.
        values = {key.lower(): (value or "") for key, value in attrs}
        if "manifest" not in values.get("rel", "").lower().split():
            return
        href = values.get("href", "").strip()
        if href:
            self.hrefs.append(href)

    # <link ... /> — HTMLParser routes these through handle_startendtag,
    # which calls handle_starttag anyway. Kept explicit for clarity.


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--base-url",
        required=True,
        help="URL the document was fetched from; relative hrefs resolve against it",
    )
    args = parser.parse_args()

    html = sys.stdin.read()

    collector = ManifestLinkParser()
    try:
        collector.feed(html)
        collector.close()
    except Exception:
        # A malformed document is not a reason to fail: we simply report no
        # manifest and let the caller fall back to probing well-known paths.
        pass

    for href in collector.hrefs:
        print(urljoin(args.base_url, href))
        return 0

    return 1


if __name__ == "__main__":
    sys.exit(main())
