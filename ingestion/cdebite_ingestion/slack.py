"""Post one message to Slack through an incoming webhook."""

import json
import urllib.request


def send(webhook_url: str, text: str) -> None:
    # Catches the Terraform placeholder. Never print the URL itself: it is a secret.
    if not webhook_url.startswith("https://hooks.slack.com/"):
        raise ValueError("The Slack webhook in SSM is not set (still a placeholder?)")
    request = urllib.request.Request(
        webhook_url,
        data=json.dumps({"text": text}).encode(),
        headers={"Content-Type": "application/json"},
    )
    # urlopen raises an error on any 4xx/5xx answer, so a failed post is never silent.
    with urllib.request.urlopen(request, timeout=15):
        pass
