{#
  latest_load(relation)
  ---------------------
  Returns only the rows of the file we ingested MOST RECENTLY.

  Use it for FULL-RELOAD sources (Google Sheets, couriers): every run writes a
  complete copy, so RAW holds one full copy per day. The newest copy is the
  truth. Rows missing from it were deleted in the source.

  We pick by _ingested_at, not by the dt=... in the path, because rerunning
  an old day writes an old dt with new data.

  Do NOT use it for incremental sources (orders, payments...): their newest
  file holds only the rows that changed in that window.

  Usage:
      with source as (
          {{ latest_load(source('sheets', 'marketing_campaigns_promos')) }}
      )
#}
{% macro latest_load(relation) -%}
    select *
    from {{ relation }}
    where _source_file = (
        select _source_file
        from {{ relation }}
        order by _ingested_at desc
        limit 1
    )
{%- endmacro %}
