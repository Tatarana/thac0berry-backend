-- Regra de carga (2026-12-30; web, página 2 da ficha): o mestre decide, por
-- campanha, se as moedas contam no peso carregado (50 moedas = 1 libra).
-- Desligado por padrão: nenhuma campanha existente muda. Permissões de sempre
-- da `campaign`: o mestre grava, os membros leem.

alter table public.campaign
  add column coins_have_weight boolean not null default false;
