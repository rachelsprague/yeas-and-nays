{#-
  A whole number with its English ordinal suffix, e.g. 119 -> '119th',
  121 -> '121st'. 11, 12 and 13 take 'th', as in 111th.
-#}
{% macro ordinal(n) -%}
    {{ n }} || case
        when {{ n }} % 100 in (11, 12, 13) then 'th'
        when {{ n }} % 10 = 1 then 'st'
        when {{ n }} % 10 = 2 then 'nd'
        when {{ n }} % 10 = 3 then 'rd'
        else 'th'
    end
{%- endmacro %}
