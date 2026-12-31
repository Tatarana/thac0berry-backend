-- Encumbrance como regra da campanha (2026-12-31; pedido do usuário): antes cada
-- ficha ligava a sua (`usesEncumbrance`, que a web deixa de ler). O mestre liga;
-- desligada por padrão. Permissões de sempre da `campaign`: o mestre grava, os
-- membros leem.

alter table public.campaign
  add column encumbrance boolean not null default false;
