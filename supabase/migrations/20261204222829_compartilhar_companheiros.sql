-- Ficha compartilhada: os companheiros animais (PlayerCharacter.companions, web,
-- 2026-12-04) entram na lista permitida; fazem parte da ficha, sem depender das
-- opções de equipamento e história. O resto da função não muda, nem as permissões.

-- O que o link mostra; null = código desconhecido, desligado ou ficha apagada.
create or replace function public.shared_character(p_token text)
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
    'formerClasses','kitSpellcasting','psionics','vistaniTribe','raceAbilityChoice','companions'];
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
