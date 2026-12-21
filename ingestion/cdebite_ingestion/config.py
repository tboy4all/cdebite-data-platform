"""Settings come from environment variables (.env locally, env_file in Docker).
Fail fast with a clear message if one is missing, rather than a cryptic error later."""

import os
from dataclasses import dataclass


def _env(name: str) -> str:
    value = os.environ.get(name, "")
    if not value:
        raise RuntimeError(f"Missing required environment variable: {name}")
    return value


@dataclass(
    frozen=True
)  # frozen = read-only after creation; settings never change mid-run
class Settings:
    platform_profile: str  # our account: raw bucket, our SSM secrets
    platform_region: str
    source_profile: str  # course account: source bucket, Supabase credentials
    source_region: str
    source_bucket: str
    raw_bucket: str
    supabase_ssm_param: str
    ssm_prefix: str
    snowflake_account: str
    snowflake_warehouse: str
    snowflake_database: str
    snowflake_loader_user: str
    snowflake_loader_role: str

    @classmethod
    def from_env(cls) -> "Settings":
        return cls(
            platform_profile=_env("PLATFORM_AWS_PROFILE"),
            platform_region=_env("PLATFORM_AWS_REGION"),
            source_profile=_env("SOURCE_AWS_PROFILE"),
            source_region=_env("SOURCE_AWS_REGION"),
            source_bucket=_env("SOURCE_BUCKET"),
            raw_bucket=_env("RAW_BUCKET"),
            supabase_ssm_param=_env("SUPABASE_SSM_PARAM"),
            ssm_prefix=_env("SSM_PREFIX"),
            snowflake_account=_env("SNOWFLAKE_ACCOUNT"),
            snowflake_warehouse=_env("SNOWFLAKE_WAREHOUSE"),
            snowflake_database=_env("SNOWFLAKE_DATABASE"),
            snowflake_loader_user=_env("SNOWFLAKE_LOADER_USER"),
            snowflake_loader_role=_env("SNOWFLAKE_LOADER_ROLE"),
        )
