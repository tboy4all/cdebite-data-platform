{#
  to_lisbon(column)
  -----------------
  UTC TIMESTAMP_NTZ (everything in staging) -> Lisbon wall-clock time.

  Use it ONLY in marts, for business questions: "which day", "which hour".
  Never hard-code +1: Portugal is UTC+1 until 2026-10-25 and UTC+0 after,
  and our data (Oct 1 to Nov 11) crosses that change. 'Europe/Lisbon' knows it.

  The 3-argument form says "this NTZ value is in UTC, show it in Lisbon".
#}
{% macro to_lisbon(column) -%}
    convert_timezone('UTC', 'Europe/Lisbon', {{ column }})
{%- endmacro %}
