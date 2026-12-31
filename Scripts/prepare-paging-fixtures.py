#!/usr/bin/env python3
"""Create an isolated large library on the local development Jellyfin server.

Uses hard links to generated test media, disables internet metadata and extraction,
and waits for scanning to finish. No production server or media is touched.
"""

import argparse
import json
import os
from pathlib import Path
import time
import urllib.parse
import urllib.request

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--count", type=int, default=1000)
args = parser.parse_args()
if not 250 <= args.count <= 5000:
    parser.error("count must be between 250 and 5000")

root = Path(__file__).resolve().parent.parent
server = root / ".testserver"
token = ""
source = server / "media/Movies/Test Movie (2024)/Test Movie (2024).mkv"
library = server / "media/PagingFixtures"
if not source.is_file():
    raise SystemExit("Run Scripts/testserver.sh setup first.")


def request(path, method="GET", body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(
        "http://localhost:8096" + path,
        data=data,
        method=method,
        headers={
            "X-Emby-Token": token,
            "Content-Type": "application/json",
            "Authorization": 'MediaBrowser Client="Swiftfin Paging Fixtures", Device="Mac", DeviceId="swiftfin-paging-fixtures", Version="1.0"'
                + (f', Token="{token}"' if token else ""),
        },
    )
    with urllib.request.urlopen(req, timeout=60) as response:
        data = response.read()
    return json.loads(data) if data else None


token = request("/Users/AuthenticateByName", "POST", {
    "Username": os.environ.get("JF_ADMIN_USER", "tester"),
    "Pw": os.environ.get("JF_ADMIN_PASSWORD", "tester"),
})["AccessToken"]

library.mkdir(parents=True, exist_ok=True)
for index in range(1, args.count + 1):
    name = f"Paging Fixture {index:04d} (2024)"
    folder = library / name
    folder.mkdir(exist_ok=True)
    destination = folder / (name + ".mkv")
    if not destination.exists():
        os.link(source, destination)
    nfo = folder / "movie.nfo"
    if not nfo.exists():
        nfo.write_text(f"<movie><title>Paging Fixture {index:04d}</title><year>2024</year></movie>")

folders = request("/Library/VirtualFolders")
existing = next((item for item in folders if item["Name"] == "Paging Fixtures"), None)
if existing is None:
    request(
        "/Library/VirtualFolders?" + urllib.parse.urlencode({
            "name": "Paging Fixtures", "collectionType": "movies", "refreshLibrary": "false",
        }),
        "POST",
        {"LibraryOptions": {
            "EnableRealtimeMonitor": False,
            "EnableInternetProviders": False,
            "SaveLocalMetadata": False,
            "EnableTrickplayImageExtraction": False,
            "EnableChapterImageExtraction": False,
            "ExtractChapterImagesDuringLibraryScan": False,
            "EnableEmbeddedTitles": False,
            "PathInfos": [{"Path": str(library)}],
            "TypeOptions": [{
                "Type": "Movie", "MetadataFetchers": [], "MetadataFetcherOrder": [],
                "ImageFetchers": [], "ImageFetcherOrder": [],
            }],
        }},
    )
request("/Library/Refresh", "POST")
deadline = time.monotonic() + 600
while time.monotonic() < deadline:
    folders = request("/Library/VirtualFolders")
    folder = next((item for item in folders if item["Name"] == "Paging Fixtures"), None)
    if folder:
        result = request("/Items?" + urllib.parse.urlencode({
            "parentId": folder["ItemId"], "recursive": "true", "includeItemTypes": "Movie", "limit": "0",
        }))
        if result["TotalRecordCount"] >= args.count:
            print(f"Paging Fixtures ready: {result['TotalRecordCount']} movies (hard-linked test media).")
            break
    time.sleep(2)
else:
    raise SystemExit("Paging fixture scan did not finish within ten minutes.")
