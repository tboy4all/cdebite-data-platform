"""One place that creates AWS clients, so every call gets the same retry policy."""

import json
from functools import cache

import boto3
from botocore.config import Config

# "standard" retry mode retries throttling AND connection errors (like the DNS
# hiccup we saw) with exponential backoff, up to 8 attempts.
_BOTO_CONFIG = Config(retries={"max_attempts": 8, "mode": "standard"})


@cache  # one Session per (profile, region): creating sessions repeatedly is slow
def _session(profile: str, region: str) -> boto3.Session:
    return boto3.Session(profile_name=profile, region_name=region)


def client(service: str, profile: str, region: str):
    return _session(profile, region).client(service, config=_BOTO_CONFIG)


def get_json_secret(name: str, profile: str, region: str) -> dict:
    """Read a SecureString SSM parameter holding JSON. The value is never logged."""
    resp = client("ssm", profile, region).get_parameter(Name=name, WithDecryption=True)
    return json.loads(resp["Parameter"]["Value"])
