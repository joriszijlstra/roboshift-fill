-- Fill > Analyse: Top 20 lunch (aantal + omzet) en Extra's en bijbestellingen.
-- Staat live in Supabase "bijvulscherm" (1 jan 2027). Leest alleen: pass_items (kassaregels met bedrag, gedeeld met Pass), untill_articles, settings.
-- Instelbaar via settings 'analyse_lunch': {"afdelingen": [...], "extra_afdelingen": [...]} (standaard BROODJES + WARME LUNCH, SUPPLEMENT).
create or replace function public.analyses_lunch(p_days integer)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare
  today date := bday(now());
  f date := today - (p_days - 1); pf date := today - (2 * p_days - 1);
  cfg jsonb := coalesce((select value from settings where key = 'analyse_lunch'), '{}');
  deps text[] := coalesce((select array(select jsonb_array_elements_text(cfg -> 'afdelingen')) where cfg ? 'afdelingen'), array['BROODJES', 'WARME LUNCH']);
  xdeps text[] := coalesce((select array(select jsonb_array_elements_text(cfg -> 'extra_afdelingen')) where cfg ? 'extra_afdelingen'), array['SUPPLEMENT']);
  res jsonb;
begin
  if not is_team() then raise exception 'geen toegang'; end if;
  with l as (
    select a.id, a.name, a.department, bday(p.ordered_at) d, p.qty, p.price
    from pass_items p join untill_articles a on a.id = p.article_id
    where a.department = any(deps) and p.ordered_at > now() - make_interval(days => 2 * p_days + 2)),
  cur as (select * from l where d >= f), prv as (select * from l where d >= pf and d < f),
  art as (select id, max(name) name, max(department) dep from l group by 1),
  -- extra's: afdelingen uit de instelling plus artikelen die met "extra" / "1 extra" / "met " beginnen, alleen met een prijs
  xa as (select a.id, a.name, a.department dep from untill_articles a
         where (a.department = any(xdeps) or a.name ~* '^(1 )?extra |^met ') and a.department !~* 'verborgen|condiment'),
  xp as (select p.article_id id, bday(p.ordered_at) d, p.qty, p.price, p.ordered_at from pass_items p join xa on xa.id = p.article_id
         where p.ordered_at > now() - interval '365 days'),
  xprice as (select id, max(price / nullif(qty, 0)) pr, max(ordered_at) last from xp where price > 0 and qty > 0 group by 1)
  select jsonb_build_object(
    'afdelingen', to_jsonb(deps),
    'extra_afdelingen', to_jsonb(xdeps),
    'alle', (select jsonb_agg(x.department order by x.q desc) from (select department, sum(sold_qty) q from untill_articles where department is not null and department !~* 'condiment|boeking|waardebon|guestplan|formitable|management|verborgen' group by 1) x),
    'cur_days', (select count(distinct d) from cur),
    'prev_days', (select count(distinct d) from prv),
    'items', (select jsonb_agg(jsonb_build_object('id', art.id, 'name', art.name, 'dep', art.dep, 'q', coalesce(c.q, 0), 'o', coalesce(c.o, 0), 'pq', coalesce(p.q, 0), 'po', coalesce(p.o, 0)))
       from art left join (select id, sum(qty) q, sum(price) o from cur group by 1) c using (id)
       left join (select id, sum(qty) q, sum(price) o from prv group by 1) p using (id)),
    'extras', (select jsonb_agg(jsonb_build_object('id', xa.id, 'name', xa.name, 'dep', xa.dep, 'prijs', xprice.pr, 'last', xprice.last,
         'q', coalesce((select sum(qty) from xp where xp.id = xa.id and d >= f), 0), 'o', coalesce((select sum(price) from xp where xp.id = xa.id and d >= f), 0),
         'pq', coalesce((select sum(qty) from xp where xp.id = xa.id and d >= pf and d < f), 0), 'po', coalesce((select sum(price) from xp where xp.id = xa.id and d >= pf and d < f), 0)))
       from xa join xprice using (id))
  ) into res;
  return res;
end $$;
revoke execute on function public.analyses_lunch(integer) from anon, public;
grant execute on function public.analyses_lunch(integer) to authenticated;
