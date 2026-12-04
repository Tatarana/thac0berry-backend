-- Compartilhar uma ficha por link, sem login (2026-12-04; proposta aprovada na
-- conversa):
-- - Só o dono da ficha cria e desliga o link. Há no máximo um link ligado por
--   ficha; um novo depois de desligar tem outro código.
-- - O visitante não ganha acesso a nenhuma tabela: quem lê é a Edge Function
--   `shared-character` (com a service_role, dentro do Supabase), que chama
--   shared_character(código) e assina o retrato.
-- - Só saem os campos de uma lista permitida (campo novo na ficha fica
--   escondido até entrar na lista). Nunca saem: caderno, campanha, nome do
--   jogador, retratos de revisão nem o registro de usos dos psiônicos. O dono
--   escolhe mostrar equipamento/dinheiro e história/descrição.
-- - Só na web; o iPad não lê nem grava esta tabela.

create table public.character_share (
  token          text primary key,
  character_id   uuid        not null references public.character on delete cascade,
  owner_id       uuid        not null references auth.users on delete cascade,
  show_equipment boolean     not null default true,
  show_story     boolean     not null default true,
  created_at     timestamptz not null default now(),
  revoked_at     timestamptz
);
create unique index character_share_ligado on public.character_share (character_id) where revoked_at is null;
alter table public.character_share enable row level security;

grant select on public.character_share to authenticated;
create policy "dono le seus links" on public.character_share for select to authenticated
  using (owner_id = (select auth.uid()));

-- Liga o link (ou, se já há um, só troca o que ele mostra). Devolve o código.
create function public.share_character(p_character uuid, p_show_equipment boolean default true, p_show_story boolean default true)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_token text;
begin
  if not exists (select 1 from public.character c
                 where c.id = p_character and c.owner_id = (select auth.uid()) and c.deleted_at is null) then
    raise exception 'not_owner' using errcode = '42501';
  end if;
  insert into public.character_share (token, character_id, owner_id, show_equipment, show_story)
  values (replace(gen_random_uuid()::text, '-', ''), p_character, (select auth.uid()), p_show_equipment, p_show_story)
  on conflict (character_id) where revoked_at is null
  do update set show_equipment = excluded.show_equipment, show_story = excluded.show_story
  returning token into v_token;
  return v_token;
end;
$$;

create function public.unshare_character(p_character uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.character_share set revoked_at = now()
  where character_id = p_character and owner_id = (select auth.uid()) and revoked_at is null;
$$;

-- Só as chaves permitidas de um objeto.
create function public.only_keys(p_data jsonb, p_keys text[])
returns jsonb
language sql immutable
set search_path = ''
as $$
  select coalesce(jsonb_object_agg(key, value), '{}'::jsonb) from jsonb_each(p_data) where key = any (p_keys);
$$;

-- Com o equipamento oculto, a CA ainda precisa dos itens de proteção em uso: saem
-- só as linhas que mexem na CA, com o nome trocado pelo tipo e o número
-- ("Ring of Protection +2"), como o src/rules/armorClass.ts da web os lê.
create function public.ac_only_items(p_items jsonb)
returns jsonb
language sql immutable
set search_path = ''
as $$
  with lines as (
    select i.ord, i.line, lower(coalesce(i.line ->> 'name', '')) as n,
           coalesce(i.line ->> 'acBonus', i.line #>> '{customItem,data,acBonus}') is not null as typed
    from jsonb_array_elements(case when jsonb_typeof(p_items) = 'array' then p_items else '[]'::jsonb end)
         with ordinality as i(line, ord)
    where coalesce(i.line ->> 'worn', 'true') <> 'false'
  ), kinds as (
    select *,
      case
        when n ~ '\ybracers of defen[cs]e\y' then 'Bracers of Defense'
        when n ~ '\yring of protection\y' then 'Ring of Protection'
        when n ~ '\ycloak of protection\y' then 'Cloak of Protection'
        when n ~ '\yshield\y' then 'Shield'
        when n ~ '\y(armou?r|mail|plate|leather|hide|brigandine|banded|splint|scale|studded)\y' then 'Armor'
        else 'Item'
      end as kind,
      replace(substring(n from '(?:^|[\s,(])([+\-−]\s?\d)\y'), ' ', '') as plus,
      coalesce(substring(n from '\yac\s*(\d{1,2})\y'), substring(n from '(\d{1,2})\s*\)?\s*$')) as bracers_ac
    from lines
  )
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'id', line -> 'id',
      'quantity', 1,
      'name', case
                when kind = 'Bracers of Defense' then concat_ws(' ', kind, 'AC ' || bracers_ac)
                when kind = 'Item' then kind
                else concat_ws(' ', kind, plus)
              end,
      'acBonus', line -> 'acBonus',
      'customItem', case when line #> '{customItem,data,acBonus}' is not null
                         then jsonb_build_object('data', jsonb_build_object('acBonus', line #> '{customItem,data,acBonus}')) end
    )) order by ord), '[]'::jsonb)
  from kinds
  where typed
     or (kind = 'Bracers of Defense' and bracers_ac is not null)
     or (kind not in ('Item', 'Bracers of Defense') and plus is not null);
$$;

-- O que o link mostra; null = código desconhecido, desligado ou ficha apagada.
create function public.shared_character(p_token text)
returns jsonb
language plpgsql stable
security definer
set search_path = ''
as $$
declare
  s public.character_share;
  c public.character;
  v_keys text[] := array[
    'name','race','characterClass','level','alignment','deity','sex','age','height','weight','hair','eyes','skin','kit',
    'combat','proficiencies','thievingSkills','toHitModifiers','damageModifiers','acModifiers','nonProficiencyPenalty',
    'thac0TargetOverrides','racialAbilities','vision','handedness','hitPointsByLevel',
    'page2Movement','page2MovementRate','xpNeededNextLevel','xpKitModifier','xpAbilityBonus','xpSubraceModifier',
    'xpLevelLimit','levelChanges','movement','weapons','languages','abilities','details','saves','hitPointsMax',
    'hitPointsCurrent','armorClass','thac0','experience','armorRating','shieldRating','spellSlotAllotments','status',
    'diedOn','activeEffects','sphereAccess','wildTalent','wizardSpellbook','wizardSchool','multiClasses',
    'formerClasses','kitSpellcasting','psionics','vistaniTribe','raceAbilityChoice'];
  v_equipment text[] := array[
    'equipment','magicItems','treasure','page2Equipment','page2TotalWeight','page2EquipmentEncumbrance',
    'page2EncumbranceTable','page2TreasureNotes','page2MagicItems','page2TreasureItems'];
  v_story text[] := array['backgroundHistory','personality','placeOfOrigin','nationality','birthDate','birthRank','allies','deathNote'];
  v_data jsonb;
  v_sheet jsonb;
  v_portrait text;
begin
  select * into s from public.character_share where token = p_token and revoked_at is null;
  if not found then return null; end if;
  select * into c from public.character where id = s.character_id and owner_id = s.owner_id and deleted_at is null;
  if not found then return null; end if;

  if s.show_equipment then v_keys := v_keys || v_equipment; end if;
  if s.show_story then v_keys := v_keys || v_story; end if;
  v_data := public.only_keys(c.data, v_keys);
  if jsonb_typeof(v_data -> 'psionics') = 'object' then
    v_data := jsonb_set(v_data, '{psionics}', (v_data -> 'psionics') - 'uses');
  end if;

  -- A folha de magia mais recente (as magias preparadas do dia).
  select public.only_keys(f.data, array['id','date','title','slotBoard','entries','wisdomAtCreation','turnUndeadUsed']
                          || case when s.show_equipment then array['magicItems'] else array[]::text[] end)
    into v_sheet
    from public.spell_sheet f
    where f.character_id = c.id and f.deleted_at is null
    order by f.data ->> 'date' desc, f.updated_at desc
    limit 1;

  select a.storage_path into v_portrait from public.attachment a where a.id = c.portrait_attachment;

  return jsonb_build_object(
    'character', v_data,
    'spellSheet', v_sheet,
    'portraitPath', v_portrait,
    'acItems', case when s.show_equipment then null else public.ac_only_items(c.data -> 'page2MagicItems') end,
    'showEquipment', s.show_equipment,
    'showStory', s.show_story,
    'schemaVersion', c.schema_version,
    'updatedAt', c.updated_at);
end;
$$;

revoke execute on function public.share_character(uuid, boolean, boolean) from public, anon;
revoke execute on function public.unshare_character(uuid) from public, anon;
revoke execute on function public.only_keys(jsonb, text[]) from public, anon, authenticated;
revoke execute on function public.shared_character(text) from public, anon, authenticated;
revoke execute on function public.ac_only_items(jsonb) from public, anon, authenticated;
grant execute on function public.share_character(uuid, boolean, boolean) to authenticated;
grant execute on function public.unshare_character(uuid) to authenticated;
grant execute on function public.shared_character(text) to service_role;
