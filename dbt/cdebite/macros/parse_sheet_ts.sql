{#
  parse_sheet_ts(column)
  ----------------------
  Google Sheets timestamps arrive as TEXT in more than one format.
  Seen on 2026-12-22:
      '2026-10-01 15:00:00'   (shifts, normal)
      '2026-10-02 3:00:00'    (shifts, ONE-digit hour)
      '2026-10-02 4:36'       (refunds, no seconds, one-digit hour)
  The project lead confirmed they are UTC, so the result is a TIMESTAMP_NTZ
  in UTC, the same convention as to_utc() for Postgres/S3.

  Step 1: regexp_replace pads a one-digit hour: ' 3:' -> ' 03:'
          ('\\d' in this file becomes the regex \d in Snowflake.)
  Step 2: try the format with seconds, then without.
          try_to_* returns NULL instead of failing, so a format we have not
          seen becomes NULL. The not_null test on the column catches it.
#}
{% macro parse_sheet_ts(column) -%}
    coalesce(
        try_to_timestamp_ntz(regexp_replace(trim({{ column }}), ' (\\d):', ' 0\\1:'), 'YYYY-MM-DD HH24:MI:SS'),
        try_to_timestamp_ntz(regexp_replace(trim({{ column }}), ' (\\d):', ' 0\\1:'), 'YYYY-MM-DD HH24:MI')
    )
{%- endmacro %}
