#!/usr/bin/env python3
"""HTTP proxy between Swiftfin and the test server that makes subtitles slow or broken.

Jellyfin extracts embedded subtitles from the whole file on the first request for them, which takes
minutes on a real library and no time on the small test files. This proxy reproduces that wait:
the first subtitle request for an item starts a countdown and every subtitle request for that item is
held until it ends. Everything else, including the websocket, passes through unchanged.

    Tools/subtitle_proxy.py --port 8097 --upstream localhost:8096

Control (resets all countdowns):  POST /_proxy/config  {"delay": 90, "fail": false}
Counters:                         GET  /_proxy/stats

Nothing is logged: request URLs carry access tokens.
"""

import argparse
import asyncio
import json
import re

# HLS subtitle segments and whole-file Stream.<format> downloads; playlists need no extraction.
SUBTITLE = re.compile(r"/videos/([^/]+)/(?:[^/]+/)?subtitles/(?!.*\.m3u8)", re.IGNORECASE)

config = {"delay": 0.0, "fail": False}
deadlines = {}
stats = {"requests": 0, "subtitleRequests": 0}


async def pipe(reader, writer):
    while data := await reader.read(65536):
        writer.write(data)
        await writer.drain()


def respond(writer, status, body=b""):
    writer.write(
        f"HTTP/1.1 {status}\r\nContent-Type: application/json\r\n"
        f"Content-Length: {len(body)}\r\nConnection: close\r\n\r\n".encode()
        + body
    )


async def handle(client_reader, client_writer, upstream):
    upstream_writer = None

    try:
        head = await client_reader.readuntil(b"\r\n\r\n")
        request_line, *headers = head.decode("latin-1").split("\r\n")[:-2]
        method, target, version = request_line.split(" ", 2)
        fields = {name.lower(): value.strip() for name, value in (h.split(":", 1) for h in headers)}
        body = await client_reader.readexactly(int(fields.get("content-length", 0)))
        path = target.split("?", 1)[0]

        if path == "/_proxy/config" and method == "POST":
            values = json.loads(body)
            config.update(delay=float(values.get("delay", 0)), fail=bool(values.get("fail", False)))
            deadlines.clear()
            return respond(client_writer, "200 OK", json.dumps(config).encode())

        if path == "/_proxy/stats":
            return respond(client_writer, "200 OK", json.dumps(stats).encode())

        # The tests poll through this proxy too; only the app's requests are counted ("Swiftfin tvOS", "Swiftfin iOS").
        if "swiftfin " in fields.get("authorization", "").lower():
            stats["requests"] += 1

        if match := SUBTITLE.search(path):
            stats["subtitleRequests"] += 1
            loop = asyncio.get_running_loop()
            deadline = deadlines.setdefault(match[1].lower(), loop.time() + config["delay"])
            fail = config["fail"]
            await asyncio.sleep(max(0, deadline - loop.time()))

            if fail:
                return respond(client_writer, "500 Internal Server Error")

        upgrade = "upgrade" in fields

        if not upgrade:
            # One request per connection, so the response never has to be parsed: it ends at EOF.
            headers = [h for h in headers if not h.lower().startswith("connection:")] + ["Connection: close"]

        upstream_reader, upstream_writer = await asyncio.open_connection(*upstream)
        upstream_writer.write("\r\n".join([request_line, *headers, "", ""]).encode("latin-1") + body)
        await upstream_writer.drain()

        if upgrade:
            await asyncio.gather(pipe(client_reader, upstream_writer), pipe(upstream_reader, client_writer))
        else:
            await pipe(upstream_reader, client_writer)
    except (ConnectionError, asyncio.IncompleteReadError):
        pass  # The player cancels requests all the time.
    finally:
        client_writer.close()

        if upstream_writer:
            upstream_writer.close()


async def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--port", type=int, default=8097)
    parser.add_argument("--upstream", default="localhost:8096", metavar="HOST:PORT")
    arguments = parser.parse_args()
    host, port = arguments.upstream.rsplit(":", 1)

    server = await asyncio.start_server(
        lambda reader, writer: handle(reader, writer, (host, int(port))), "localhost", arguments.port
    )

    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    asyncio.run(main())
