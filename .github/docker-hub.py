"""Turns README.md into the Docker Hub page. Usage: docker-hub.py [--push]

Docker Hub drops `align`, CSS and `<picture>` sources, and shows every image on
its own line. So the top of the page becomes a table and the badges use <ruby>.
"""
import json
import os
import re
import sys
import urllib.request

REPO = "Shmayro/dockerify-android"
IMAGE = "shmayro/dockerify-android"
SHORT = "Android emulator in Docker: native speed, web access, ARM apps, a folder shared with your server."
RAW = f"https://raw.githubusercontent.com/{REPO}/main/"
BLOB = f"https://github.com/{REPO}/blob/main/"
# Larger than the space it gets, so the browser shares the width with the text.
SCREENSHOT = f'<img alt="Dockerify Android" src="{RAW}doc/dockerify-android-web-preview-large.png" />'


def convert(text):
    text = re.sub(
        r'<picture>.*?</picture>\n\n(.*?)<br clear="right"/>\n',
        lambda m: f"<table>\n<tr>\n<td>\n\n{m[1]}</td>\n<td>\n\n{SCREENSHOT}\n\n</td>\n</tr>\n</table>\n",
        text, count=1, flags=re.S)
    text = re.sub(
        r"^\[!\[([^\]]+)\]\((https://img\.shields\.io/[^)]+)\)\]\(([^)]+)\)$",
        r'<ruby><a href="\3"><img alt="\1" src="\2" /></a></ruby>', text, flags=re.M)
    text = re.sub(r"(!\[[^\]]*\]\()/?(?!https?:)([^)]+)", rf"\1{RAW}\2", text)
    return re.sub(r"(?<!!)(\[[^\]]*\]\()/?(?!https?:|mailto:|#|/)([^)]+)", rf"\1{BLOB}\2", text)


def call(method, path, body, token=None):
    api = os.environ.get("DOCKERHUB_API", "https://hub.docker.com")
    headers = {"Content-Type": "application/json", "User-Agent": "docker-hub-sync"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(api + path, json.dumps(body).encode(), headers, method=method)
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


page = convert(open("README.md", encoding="utf-8").read())
if len(SHORT) > 100 or len(page.encode()) > 25000:
    sys.exit("Too long for Docker Hub")
if "--push" not in sys.argv:
    print(page, end="")
    sys.exit()
login = {"username": os.environ["DOCKERHUB_USERNAME"], "password": os.environ["DOCKERHUB_TOKEN"]}
token = call("POST", "/v2/users/login", login)["token"]
saved = call("PATCH", f"/v2/repositories/{IMAGE}/", {"description": SHORT, "full_description": page}, token)
if saved["full_description"].strip() != page.strip():
    sys.exit("Docker Hub did not keep the page as sent")
print("Docker Hub page updated")
