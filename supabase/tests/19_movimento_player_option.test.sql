-- Movimento do Player's Option (2026-12-31): começa desligado; o mestre liga; o jogador lê,
-- mas não muda; quem é de fora não vê.
begin;
create extension if not exists pgtap with schema extensions;
select plan(5);

insert into auth.users (id, email, aud, role) values
  ('77777777-7777-7777-7777-777777777777', 'mestre@teste.dev', 'authenticated', 'authenticated'),
  ('88888888-8888-8888-8888-888888888888', 'jogador@teste.dev', 'authenticated', 'authenticated'),
  ('99999999-9999-9999-9999-999999999999', 'outro@teste.dev', 'authenticated', 'authenticated');

set local role authenticated;

select set_config('request.jwt.claims', '{"sub":"77777777-7777-7777-7777-777777777777","role":"authenticated"}', true);
insert into public.campaign (id, name) values ('c0000000-0000-0000-0000-000000000001', 'Sigil');
select is((select player_option_movement from public.campaign), false, 'campanha nova: regra desligada');
update public.campaign set player_option_movement = true, version = 1 where id = 'c0000000-0000-0000-0000-000000000001';
select is((select player_option_movement from public.campaign), true, 'o mestre liga');
select public.set_campaign_invite('c0000000-0000-0000-0000-000000000001', 'MESA');

select set_config('request.jwt.claims', '{"sub":"88888888-8888-8888-8888-888888888888","role":"authenticated"}', true);
select public.join_campaign('MESA', 'Ana');
select is((select player_option_movement from public.campaign), true, 'o jogador lê a configuração');
update public.campaign set player_option_movement = false where id = 'c0000000-0000-0000-0000-000000000001';
select is((select player_option_movement from public.campaign), true, 'o jogador não muda');

select set_config('request.jwt.claims', '{"sub":"99999999-9999-9999-9999-999999999999","role":"authenticated"}', true);
select is((select count(*)::int from public.campaign), 0, 'quem é de fora não vê');

select * from finish();
rollback;
