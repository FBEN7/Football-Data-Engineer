-- M5: two rows per match (one per team). Shots from both StatsBomb and football-data are
-- kept side by side: M6 compares them.
with sides as (
    -- One row per team and match, built with a cross join on (home, away) rather than a
    -- UNION ALL of the same relation twice.
    select * from (values (true), (false)) as s(is_home)
),
match_sides as (
    select mc.statsbomb_match_id as match_key,
           case when s.is_home then mc.home_team else mc.away_team end as team_key,
           s.is_home,
           case when s.is_home then tm.home_goals else tm.away_goals end as goals_for,
           case when s.is_home then tm.away_goals else tm.home_goals end as goals_against
    from {{ ref('int_matches__crosswalk') }} mc
    inner join {{ ref('stg_transfermarkt__games') }} tm
        on tm.game_id = mc.transfermarkt_game_id
    cross join sides s
),
team_metrics as (
    select
        tc.match_key,
        tc.team_key,
        tc.is_home,
        tc.goals_for,
        tc.goals_against,
        count(s.event_id) as shots_statsbomb,
        sum(s.xg) as xg_for
    from match_sides tc
    left join {{ ref('stg_statsbomb__shots') }} s
        on s.match_id = tc.match_key
       and s.team_id = coalesce(
            (select statsbomb_team_id from {{ ref('team_crosswalk') }} c where c.canonical_name = tc.team_key),
            -1
       )
    group by tc.match_key, tc.team_key, tc.is_home, tc.goals_for, tc.goals_against
),
football_shots as (
    select mc.statsbomb_match_id as match_key,
           case when s.is_home then mc.home_team else mc.away_team end as team_key,
           case when s.is_home then fd.home_shots else fd.away_shots end as shots_football_data
    from {{ ref('int_matches__crosswalk') }} mc
    inner join {{ ref('stg_football_data__matches') }} fd
        on fd.match_key = mc.football_data_match_key
    cross join sides s
)
select
    tm.match_key::bigint                      as match_key,
    tm.team_key::varchar                      as team_key,
    tm.is_home::boolean                       as is_home,
    tm.goals_for::integer                     as goals_for,
    tm.goals_against::integer                 as goals_against,
    tm.shots_statsbomb::bigint                as shots_statsbomb,
    fs.shots_football_data::integer           as shots_football_data,
    coalesce(tm.xg_for, 0)::double            as xg_for,
    coalesce(opp.xg_for, 0)::double           as xg_against,
    case when tm.is_home then dm.implied_prob_home
         else dm.implied_prob_away end         as implied_win_prob
from team_metrics tm
join team_metrics opp
    on opp.match_key = tm.match_key
   and opp.is_home <> tm.is_home
left join football_shots fs
    on fs.match_key = tm.match_key
   and fs.team_key = tm.team_key
left join {{ ref('dim_match') }} dm
    on dm.match_key = tm.match_key
