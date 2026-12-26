"""Post one message to Slack through an incoming webhook."""

import json
import urllib.request


def send(webhook_url: str, text: str) -> None:
    # Catches the Terraform placeholder. Never print the URL itself: it is a secret.
    if not webhook_url.startswith("https://hooks.slack.com/"):
        raise ValueError("The Slack webhook in SSM is not set (still a placeholder?)")
    # Rule S310 (unsafe URLs) is fine here: the check above only allows https://hooks.slack.com/.
    request = urllib.request.Request(  # noqa: S310
        webhook_url,
        data=json.dumps({"text": text}).encode(),
        headers={"Content-Type": "application/json"},
    )
    # urlopen raises an error on any 4xx/5xx answer. A 2xx alone is not enough: a wrong URL
    # can lead to a normal web page. Slack answers exactly "ok" when it accepts a message.
    with urllib.request.urlopen(request, timeout=15) as response:  # noqa: S310
        body = response.read(200).decode(errors="replace").strip()
    if body != "ok":
        raise RuntimeError("Slack did not answer 'ok'. Check the webhook URL in SSM.")
