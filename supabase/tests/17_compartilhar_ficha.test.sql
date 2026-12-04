-- Compartilhar a ficha por link (2026-12-04): só o dono liga e desliga; o
-- visitante não lê tabela nem função; a função (service_role) devolve só os
-- campos permitidos; desligar ou apagar a ficha derruba o link.
begin;
create extension if not exists pgtap with schema extensions;
select plan(21);

insert into auth.users (id, email, aud, role) values
  ('eeeeeeee-0000-0000-0000-000000000001', 'dona@teste.dev', 'authenticated', 'authenticated'),
  ('eeeeeeee-0000-0000-0000-000000000002', 'outro@teste.dev', 'authenticated', 'authenticated');

select has_table('public', 'character_share', 'tabela dos links');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"eeeeeeee-0000-0000-0000-000000000001","role":"authenticated"}', true);
insert into public.character (id, data) values ('ce000000-0000-0000-0000-000000000001',
  '{"name":"Sadira","level":3,"playerName":"Fulana","campaignID":"x","campoNovo":"segredo",
    "backgroundHistory":"nasceu em Tyr","companions":[{"id":"k","name":"Bruno","hitPointsMax":20,"hitPointsCurrent":12}],"treasure":{"gold":9},
    "page2MagicItems":[{"id":"a","name":"Ring of Protection +2 of the Veiled Queen","quantity":1},
      {"id":"b","name":"Bracers of Defense (AC 6)","quantity":1},{"id":"c","name":"Potion of Healing","quantity":3},
      {"id":"d","name":"Cloak of Protection +1","quantity":1,"worn":false},{"id":"e","name":"Heirloom Amulet","quantity":1,"acBonus":1}],
    "psionics":{"powers":[],"uses":[{"id":"u","psp":3}]}}');
insert into public.spell_sheet (id, character_id, data) values
  ('5e000000-0000-0000-0000-000000000001', 'ce000000-0000-0000-0000-000000000001', '{"title":"Dia 1","date":"2026-12-01T00:00:00Z","inkNotes":"x","magicItems":[]}'),
  ('5e000000-0000-0000-0000-000000000002', 'ce000000-0000-0000-0000-000000000001', '{"title":"Dia 2","date":"2026-12-02T00:00:00Z","sessionID":"s","magicItems":[]}');

select lives_ok($$select public.share_character('ce000000-0000-0000-0000-000000000001')$$, 'a dona liga o link');
select matches((select token from public.character_share), '^[0-9a-f]{32}$', 'código aleatório');
select is(public.share_character('ce000000-0000-0000-0000-000000000001', true, false),
  (select token from public.character_share), 'ligar de novo mantém o código e muda o que mostra');
select throws_ok($$select public.shared_character((select token from public.character_share))$$, '42501', null, 'nem a dona chama a leitura do visitante');
select set_config('teste.token', (select token from public.character_share), true);

select set_config('request.jwt.claims', '{"sub":"eeeeeeee-0000-0000-0000-000000000002","role":"authenticated"}', true);
select is((select count(*)::int from public.character_share), 0, 'outro usuário não vê o link');
select throws_ok($$select public.share_character('ce000000-0000-0000-0000-000000000001')$$, '42501', 'not_owner', 'nem cria um para ficha alheia');
select public.unshare_character('ce000000-0000-0000-0000-000000000001');

set local role anon;
select throws_ok($$select * from public.character_share$$, '42501', null, 'anônimo não lê a tabela');
select throws_ok($$select public.shared_character(current_setting('teste.token'))$$, '42501', null, 'nem chama a função');

set local role service_role;
select is(public.shared_character(current_setting('teste.token')) #>> '{character,name}', 'Sadira', 'a função da borda lê (e o outro usuário não desligou)');
select ok(not (public.shared_character(current_setting('teste.token')) -> 'character') ?| array['playerName','campaignID','campoNovo','backgroundHistory'],
  'sem nome do jogador, campanha, campo fora da lista nem história desligada');
select is(public.shared_character(current_setting('teste.token')) #>> '{character,treasure,gold}', '9', 'equipamento ligado aparece');
select is(public.shared_character(current_setting('teste.token')) #>> '{character,companions,0,name}', 'Bruno', 'os companheiros animais aparecem');
select ok(not (public.shared_character(current_setting('teste.token')) #> '{character,psionics}') ? 'uses', 'sem o registro de usos');
select is(public.shared_character(current_setting('teste.token')) #>> '{spellSheet,title}', 'Dia 2', 'a folha de magia mais recente');
select ok(not (public.shared_character(current_setting('teste.token')) -> 'spellSheet') ?| array['inkNotes','sessionID'], 'sem tinta nem sessão');
select is(public.shared_character('00000000000000000000000000000000'), null, 'código desconhecido: nada');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"eeeeeeee-0000-0000-0000-000000000001","role":"authenticated"}', true);
select public.share_character('ce000000-0000-0000-0000-000000000001', false, false);
set local role service_role;
select ok(not (public.shared_character(current_setting('teste.token')) -> 'character') ?| array['treasure','page2MagicItems'], 'equipamento oculto não sai');
select is(public.shared_character(current_setting('teste.token')) #>> '{character,companions,0,hitPointsCurrent}', '12', 'mesmo sem equipamento e história');
select is(public.shared_character(current_setting('teste.token')) -> 'acItems',
  '[{"id":"a","name":"Ring of Protection +2","quantity":1},{"id":"b","name":"Bracers of Defense AC 6","quantity":1},{"id":"e","name":"Item","quantity":1,"acBonus":1}]'::jsonb,
  'para a CA, só os itens de proteção em uso, sem o nome de verdade');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"eeeeeeee-0000-0000-0000-000000000001","role":"authenticated"}', true);
select public.unshare_character('ce000000-0000-0000-0000-000000000001');
set local role service_role;
select is(public.shared_character(current_setting('teste.token')), null, 'desligado: nada');

select * from finish();
rollback;
