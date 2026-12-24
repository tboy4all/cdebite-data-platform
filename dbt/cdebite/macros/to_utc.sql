{#
  to_utc(column)
  --------------
  Turns a TIMESTAMP_LTZ column into a TIMESTAMP_NTZ that holds UTC wall-clock time.

  Why: LTZ values are *displayed and truncated* in the session time zone
  (Snowflake's default is America/Los_Angeles). date_trunc('day', ...) or
  hour(...) on an LTZ column therefore depends on who runs the query.
  After this macro, every timestamp in staging is plain UTC, the same
  convention as the Google Sheets (confirmed UTC by the project lead).

  convert_timezone('UTC', x) -> TIMESTAMP_TZ at +00:00
  ::timestamp_ntz             -> drop the offset, keep the UTC clock time

  Usage:  {{ to_utc('placed_at') }} as placed_at
#}
{% macro to_utc(column) -%}
    convert_timezone('UTC', {{ column }})::timestamp_ntz
{%- endmacro %}
