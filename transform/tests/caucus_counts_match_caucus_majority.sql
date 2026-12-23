-- Each vote's exported caucus Yeas and Nays (votes.d_caucus_yeas etc.) give
-- the same majority position as int_caucus_majority, under the rule the site
-- applies to them for /votes/parties/ (Yan.caucus_majority in
-- site/_plugins/yan_data/activity.rb): more Yeas is yes, more Nays is no, even is none.
-- A row here means the counts or the rule have drifted apart.
with exported as (
    select vote_id, 'D' as caucus_party, d_caucus_yeas as yeas, d_caucus_nays as nays from {{ ref('votes') }}
    union all
    select vote_id, 'R', r_caucus_yeas, r_caucus_nays from {{ ref('votes') }}
),

site_rule as (
    select
        vote_id,
        caucus_party,
        case when yeas > nays then 'yes' when nays > yeas then 'no' end as majority_position
    from exported
)

select site_rule.vote_id, site_rule.caucus_party,
       site_rule.majority_position as site_position, m.majority_position as model_position
from site_rule
left join {{ ref('int_caucus_majority') }} as m
    on m.vote_id = site_rule.vote_id and m.caucus_party = site_rule.caucus_party
where site_rule.majority_position is distinct from m.majority_position
