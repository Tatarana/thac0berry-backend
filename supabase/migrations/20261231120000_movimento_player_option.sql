-- Movimento de combate do Player's Option: Combat & Tactics (2026-12-31; web,
-- página 2 da ficha e celular): regra opcional que o mestre liga por campanha.
-- Desligada por padrão. Permissões de sempre da `campaign`: o mestre grava, os
-- membros leem.

alter table public.campaign
  add column player_option_movement boolean not null default false;
