# Modelo de dados e sincronização

Versão 2, 2026-10-05, aprovada (decisões na seção 8). Movido do repo `thac0berry-ipad`.
**Ainda não implementado:** as migrações entram em `supabase/migrations/`, uma fase por vez.
O texto não depende do backend escolhido. Funciona em Postgres (Supabase, Neon) e em
SQLite (Cloudflare D1), trocando `jsonb` por `json`. Onde a escolha muda algo, está
indicado.

## 1. Ponto de partida (o app hoje)

- Tudo fica num único `Documents/library.json` por aparelho (`CharacterLibrary`):
  campanhas, personagens, magias favoritas e preferência de papel do caderno. O arquivo
  tem `schemaVersion` (hoje 1).
- **Campanha** (`Campaign`) guarda dentro dela as **sessões** (`Session`) e as
  **páginas do caderno** (`NotebookEntry`). O caderno já é da campanha, compartilhado
  por quem joga nela.
- **Personagem** (`PlayerCharacter`) tem uns 70 campos guardados, aponta para a
  campanha por `campaignID` (ou fica sem campanha, o "Sandbox") e guarda dentro dele as
  **folhas de magia** (`SpellSheet`), uma por dia de jogo, ligadas à sessão por
  `sessionID`.
- **Todos os ids já são UUID gerados no aparelho.** Isso é ótimo para sincronizar: o
  aparelho cria registros offline sem pedir id ao servidor.
- **Binários embutidos em base64:** retrato (`portraitImageData`), desenho do caderno
  (`drawingData`) e anotações à tinta da folha (`inkNotes`).
- **Dados de referência** (magias, kits, regras, itens) são JSON estático, com fonte
  única e schemas no repo `thac0berry-data` (o app iPad carrega uma cópia). As fichas apontam para eles por id (`matchedSpellID`,
  `matchedItemID`, `matchedProficiencyID`…).

## 2. Princípios

1. **Offline primeiro no iPad.** O app continua funcionando sem rede, como hoje. O
   servidor é o ponto de encontro entre aparelhos e jogadores, não um pré-requisito
   para jogar.
2. **Sincronizar por registro, não pelo arquivo inteiro.** Uma edição na folha de
   magia de hoje não pode disputar com uma página do caderno escrita por outro
   jogador.
3. **Formato JSON das fichas preservado.** Personagem e folha de magia vão para o
   servidor como documento JSON, o mesmo `Codable` de hoje, com algumas colunas
   extraídas para listar e filtrar. Normalizar 70 campos que mudam toda semana em
   tabelas relacionais custaria caro e não traz ganho: ninguém consulta "todos os
   personagens com Força 18".
4. **Binários fora do JSON:** em armazenamento de arquivos, referenciados por hash.
5. **Dados de referência fora do banco:** arquivos estáticos versionados (CDN), como
   já são. **Os ids de referência são contrato:** nunca renomear um id de magia, kit
   ou item, senão as fichas salvas perdem o vínculo.

## 3. Entidades

| Entidade | Dono | Quem lê | Quem edita | Hoje vive em |
|---|---|---|---|---|
| `user` | (conta) | o próprio | o próprio | não existe |
| `user_preferences` | usuário | o próprio | o próprio | `library.json` (favoritas, papel padrão); só na web por enquanto: nome padrão do jogador, campanha ativa do DM e configurações do Combat Tracker |
| `campaign` | quem criou (mestre) | membros | mestre | `Campaign` |
| `campaign_member` | campanha | membros | mestre | não existe |
| `session` | campanha | membros | mestre e jogadores | `Campaign.sessions` |
| `notebook_entry` | **autor** (jogador) | **só o autor** (Q3) | só o autor | `Campaign.notebookEntries` |
| `character` | jogador | completo: dono, mestre, quem tem acesso temporário; **resumo**: demais membros (Q2) | dono, mestre e quem tem acesso temporário (Q1) | `PlayerCharacter` (sem as folhas) |
| `character_grant` | personagem | mestre, dono, beneficiado | mestre (concede e revoga) | não existe |
| `spell_sheet` | personagem | igual à ficha completa do personagem | igual ao personagem | `PlayerCharacter.spellSheets` |
| `attachment` | dono do registro que o usa | igual ao registro | o dono | base64 no JSON |
| `encounter` | quem criou (mestre) | o mestre | o mestre | só na web (Combat Tracker; antes, no aparelho) |
| `dm_table` | quem criou (mestre) | o mestre | o mestre | só na web (tabelas do mestre no Table Grimoire, GT5) |
| `custom_magic_item` | quem criou (mestre ou jogador) | o dono; o mestre da campanha; os membros, se compartilhado | o dono | só na web (itens mágicos criados; a ficha guarda uma cópia curta) |
| `encounter_view` | encontro (mestre) | membros da campanha | o mestre, só pelas funções | só na web (vista filtrada do encontro para os jogadores, Combat Tracker ao vivo) |
| `combat_message` | encontro e personagem | o mestre da campanha e quem fala pelo personagem | só pelas funções: manda quem pode, aceita quem recebe | só na web (Combat Tracker interativo) |
| `character_share` | dono do personagem | o dono; o visitante só pela função `shared-character`, com o código do link | o dono, só pelas funções | só na web (compartilhar a ficha sem login: campos de uma lista permitida, companheiros animais incluídos; nunca caderno, campanha ou nome do jogador; equipamento e história à escolha) |

**Acesso temporário (Q1):** quando um jogador falta, o mestre concede a outro jogador
acesso de edição à ficha do ausente (`character_grant`). O acesso vale até o mestre
revogar ou até `expires_at`. **Assumido:** o padrão é 24 h, para cobrir uma sessão sem
ficar aberto para sempre. O dono continua com acesso total.

**Caderno individual (Q3):** cada jogador lê e escreve só as próprias anotações; nem o
mestre lê. **Por personagem (2026-10-06, pedido do usuário):** cada personagem de cada
jogador tem o seu caderno (`notebook_entry.character_id`), inclusive no Sandbox; a
campanha virou opcional. No iPad é o formato 2 do `library.json`. Anotações "públicas" para a campanha ficam para o futuro. Isso **muda o conceito atual do app**: hoje o
caderno é da campanha e compartilhado no aparelho. Na migração, as páginas existentes
ficam com o dono do aparelho que as enviar primeiro.

**Mudança de forma em relação ao app:** sessões, páginas do caderno e folhas de magia
deixam de ser arrays dentro do pai e viram registros próprios. Para o app, isso vale
só na **camada de sincronização**: o `library.json` local pode continuar aninhado.

## 4. Esboço das tabelas (Postgres)

Toda tabela sincronizável tem as **colunas de sincronização**:

| Coluna | Para quê |
|---|---|
| `id uuid` | O mesmo UUID que o app já gera |
| `version bigint` | Incrementa a cada gravação aceita (controle de concorrência) |
| `updated_at timestamptz` | Hora **do servidor**; o relógio do aparelho não é confiável |
| `updated_by uuid` | Quem gravou por último |
| `change_seq bigint` | Número sequencial global do servidor, usado como cursor do "o que mudou desde…" |
| `deleted_at timestamptz` | Exclusão como marcação (*tombstone*), para outros aparelhos ficarem sabendo |
| `schema_version int` | Versão do formato do `data` (ver §6.6) |

```sql
create table campaign (
  id uuid primary key, owner_id uuid not null references auth.users,
  name text not null, started_date date, notes text, is_archived bool default false,
  enabled_settings text[],            -- null = todas as ambientações
  coins_have_weight bool not null default false, -- regra de carga: 50 moedas = 1 lb (2026-12-30)
  player_option_movement bool not null default false, -- movimento do Combat & Tactics (2026-12-31)
  encumbrance bool not null default false, -- regra de carga nas fichas da campanha (2026-12-31; substitui usesEncumbrance da ficha)
  /* colunas de sincronização */ );

create table campaign_member (
  campaign_id uuid references campaign, user_id uuid references auth.users,
  role text not null check (role in ('gm','player')),      -- quem cria a campanha é 'gm'
  joined_at timestamptz default now(),
  primary key (campaign_id, user_id));

create table session (
  id uuid primary key, campaign_id uuid not null references campaign,
  date date not null, title text, summary text, is_archived bool default false,
  /* colunas de sincronização */ );

create table notebook_entry (
  id uuid primary key,
  character_id uuid references character,           -- caderno por personagem (2026-10-06)
  campaign_id uuid references campaign,             -- opcional desde 2026-10-06
  author_id uuid not null references auth.users,    -- caderno individual (Q3)
  -- futuro: visibility text default 'private' ('private' | 'campaign') para
  -- anotações públicas; entra como coluna nova, sem migrar as existentes
  date timestamptz, title text, text text, kind text, paper_style text,
  drawing_attachment uuid references attachment,
  drawing_image_attachment uuid references attachment, -- PNG do desenho, para a web (2026-10-06)
  /* colunas de sincronização */ );

create table character (
  id uuid primary key, owner_id uuid not null references auth.users,
  campaign_id uuid references campaign,          -- null = Sandbox
  -- colunas extraídas do JSON, só para listar e filtrar:
  name text, character_class text, level int, status text,
  portrait_attachment uuid references attachment,
  data jsonb not null,                           -- PlayerCharacter sem spellSheets/portrait
  /* colunas de sincronização */ );

create table character_grant (                    -- acesso temporário (Q1)
  id uuid primary key, character_id uuid not null references character,
  grantee_id uuid not null references auth.users, granted_by uuid not null references auth.users,
  created_at timestamptz default now(),
  expires_at timestamptz not null,               -- padrão: +24 h
  revoked_at timestamptz);

create table spell_sheet (
  id uuid primary key, character_id uuid not null references character,
  session_id uuid references session, date timestamptz, title text,
  ink_attachment uuid references attachment,
  data jsonb not null,                           -- slotBoard, entries, magicItems, wisdomAtCreation, turnUndeadUsed
  /* colunas de sincronização */ );

create table user_preferences (
  user_id uuid primary key references auth.users,
  favorite_spell_ids text[] default '{}', default_notebook_paper_style text,
  default_player_name text,                      -- nome padrão do jogador nos personagens novos (web, 2026-10-10)
  dm_active_campaign_id uuid references campaign, -- campanha ativa do modo DM (web, 2026-10-12)
  dm_active_one_shot boolean default false,       -- true = One-shot (sem campanha)
  combat_settings jsonb,                          -- configurações do Combat Tracker (web)
  /* colunas de sincronização */ );

create table encounter (                          -- encontro do Combat Tracker (web, 2026-10-12)
  id uuid primary key, owner_id uuid not null references auth.users,
  campaign_id uuid references campaign,           -- null = One-shot
  data jsonb not null,                            -- o Encounter da web: combatentes, rodada, iniciativa, histórico, log
  /* colunas de sincronização */ );

create table attachment (
  id uuid primary key, owner_id uuid not null references auth.users,
  sha256 text not null, mime text not null, bytes int not null,
  storage_path text not null,                    -- ex.: attachments/<owner>/<sha256>
  created_at timestamptz default now());

create table record_history (                     -- versões anteriores (ver §6.3)
  table_name text, record_id uuid, version bigint, data jsonb,
  replaced_at timestamptz default now(), replaced_by uuid,
  primary key (table_name, record_id, version));
```

**Permissões:** no Supabase, via *Row Level Security*; em backend próprio, na API. Em
resumo:
- `character` e `spell_sheet`: leem e escrevem o dono, o mestre da campanha e quem
  tiver um `character_grant` válido (não revogado nem expirado). Os demais membros
  veem só o resumo: nome, classe, nível e PV, por uma *view* com essas colunas.
- `campaign` e `campaign_member`: membros leem; o mestre edita, convida, remove e
  apaga.
- `session`: membros leem; mestre e jogadores criam e editam.
- `notebook_entry`: só o autor.
- `character_grant`: o mestre cria e revoga; o dono e o beneficiado leem.
- `user_preferences`: só o próprio usuário.
- `encounter`: só o mestre que criou (na Fase 1, o dono; a campanha, se houver, também é dele).

### 4.1 Como ficou na implementação da Fase 1

O esboço acima é o desenho geral. A migração
`supabase/migrations/20261005120000_fase1_sync_pessoal.sql` o implementa com estes
detalhes:
- **Resumo calculado pelo banco.** `character.name`, `character_class`, `level` e
  `status`, e também `spell_sheet.title`, são colunas *geradas* a partir do JSON
  `data`. O cliente não as grava, e elas nunca divergem da ficha.
- **Datas como `timestamptz`.** Inclui `session.date`. A data do dia de magia fica
  dentro do JSON da folha.
- **`spell_sheet.owner_id` e `session.owner_id`** repetem o dono, para simplificar as
  permissões.
- **`conflicted_at`** em toda tabela sincronizável: preenchida quando a gravação
  chegou baseada numa versão antiga (§6.3).
- **`record_history` gravado, mas invisível para o cliente** (RLS sem políticas). A
  leitura e o "restaurar" entram junto com a tela do app, por uma função própria.
- **Fase 2a, membros e convites** (`20261013120000_fase2a_membros_e_convites.sql`,
  2026-10-13): `campaign_member` (o mestre é `gm`, pelo trigger na criação da
  campanha; os jogadores entram como `player`, com o nome que aparece para o grupo)
  e `campaign_invite` (um código ativo por campanha, sem prazo, único entre os ativos
  de todas as campanhas e sem diferenciar maiúsculas; o mestre gera um aleatório de
  6 caracteres sem 0/O e 1/I, ou escolhe o dele, de 4 a 24 letras, algarismos e
  hífen). Membros e convites só mudam por funções (`set_campaign_invite`,
  `revoke_campaign_invite`, `join_campaign`, `remove_campaign_member`); o cliente só
  lê as tabelas. Membros leem a campanha e as sessões, e criam e editam sessões; só o
  mestre vê o código (`20261013150000_sessao_so_quem_criou.sql`, decisão do
  usuário: só quem criou a sessão, ou o mestre, edita, fecha e apaga; os outros
  membros leem e criam as suas). Jogador que sai ou é removido, e campanha apagada: as fichas
  dos jogadores voltam ao Sandbox.
- **Fase 2b, fichas na campanha** (`20261013180000_fase2b_fichas_na_campanha.sql`,
  2026-10-13): o dono põe a ficha numa campanha de que é membro; o mestre da
  campanha lê e edita a ficha e as folhas de magia (`can_access_character`). A trava
  `character_guard` impede trocar o dono e só deixa o dono apagar a ficha ou tirá-la
  da campanha (as funções que devolvem fichas ao Sandbox ligam `thac0berry.system`
  para passar). A folha criada pelo mestre fica no nome do dono da ficha
  (`spell_sheet_owner`). Retrato e tinta seguem a ficha: quem a lê lê os arquivos
  (`can_read_attachment`, também no Storage). O caderno continua só do autor. Ainda
  sem o resumo do grupo para os outros jogadores nem `character_grant` (Fase 2c).
- **Fase 2c, grupo e acesso temporário** (`20261013210000_fase2c_grupo_e_acesso_temporario.sql`,
  2026-10-13): o resumo do grupo é a função `campaign_party(campanha)`, e não uma
  *view* (precisa passar pelo RLS da ficha só nas colunas do resumo): nome de quem
  joga, nome, classe, nível, estado, PV e se a conta pode abrir a ficha; só para
  membros. `character_grant` com `grant_character_access` (só o mestre, para um
  jogador da campanha que não é o dono; de 1 a 168 h, padrão 24 h; o novo substitui
  o anterior da mesma pessoa) e `revoke_character_access` (o mestre, ou quem recebeu
  devolvendo). O acesso vale enquanto não expira, não é revogado, a ficha está na
  campanha e quem recebeu é membro; com ele, lê e edita a ficha e as folhas, mas não
  apaga nem tira da campanha.
- **Fase 3, R1: ficha ao vivo** (`20261014120000_fase3_r1_ficha_ao_vivo.sql`,
  2026-10-14): `character` e `spell_sheet` na publicação `supabase_realtime`. O
  Realtime respeita o RLS (cada um só é avisado das linhas que pode ler); o aviso só
  diz que a linha mudou, e o cliente relê pela API. Sem edição pendente, o cliente
  aplica a versão nova; com edição pendente, grava por cima (o conflito de sempre).
- **Fase 3, R2: campanha ao vivo** (`20261014150000_fase3_r2_campanha_ao_vivo.sql`,
  2026-10-14): `campaign_pulse`, uma linha por campanha com a hora da última
  mudança, atualizada por gatilhos (campanha, fichas ao entrar/mudar/sair, folhas,
  sessões, membros, acessos temporários). Só os membros a leem e ela está no
  Realtime; o aviso não leva dado, e a página relê o que mostra pelas consultas de
  sempre. É o que deixa um jogador ver os PV de um colega mudarem sem poder ler a
  ficha dele. Com isso a **Fase 3** (tempo real) cobre a ficha e a campanha; o
  Combat Tracker ficou de fora (decisão do usuário).
- **Tabelas do mestre** (`20261014180000_gt5_tabelas_do_mestre.sql`, 2026-10-14):
  `dm_table`, o JSON da tabela em `data` (título, dado, cabeçalhos, linhas, notas,
  origem), `name` gerado do título; só o dono lê e grava (os jogadores não veem); a
  campanha, se houver, é dele (nula = One-shot). Copiar para outra campanha é um
  INSERT novo (cópia independente), pela web.
- **Itens mágicos criados** (`20261024120000_itens_magicos_customizados.sql`,
  2026-10-24): `custom_magic_item`, o item em `data` (subconjunto do
  `magic-item.schema.json` do thac0berry-data), `name` gerado; `visibility`
  'private' ou 'campaign' (exige campanha). Lê o dono, o mestre da campanha
  (inclusive os privados dos jogadores dela) e, se compartilhado, os membros;
  só o dono grava, numa campanha de que é membro ou sem campanha. A ficha do
  personagem guarda o id e uma cópia curta do item (`customItemID`), que se
  atualiza quando quem pode editar a ficha a abre e o item mudou; "dar o item a
  um personagem" é o mestre gravando a linha na ficha (ele já edita as fichas
  da campanha, Fase 2b).
- **Combat Tracker ao vivo, L1** (`20261014210000_combate_ao_vivo_l1_vista_dos_jogadores.sql`,
  2026-10-14): `encounter_view`, a vista **filtrada** de um encontro (o que os
  jogadores podem ver; PV, CA, moral, XP e notas dos inimigos ficam no aparelho do
  mestre). Uma linha por encontro, substituída inteira: não segue o contrato de
  versão. Só se escreve por `publish_encounter_view(encontro, json)` (o dono do
  encontro, que tem de ser de uma campanha dele) e `unpublish_encounter_view`; os
  membros da campanha leem, e a tabela está no Realtime.
- **Combat Tracker interativo, I1** (`20261015120000_combate_interativo_i1_mensagens.sql`,
  2026-10-15): `combat_message`, mensagens de um encontro entre o mestre e um
  personagem (`kind` + `payload`, genéricos; o significado fica na web). Decisão do
  usuário: **quem recebe aceita** antes de valer — o mestre aceita o que o jogador
  manda (iniciativa, d20 de salvamento) para entrar no Combat Tracker; o jogador
  aceita o que o mestre manda (dano, cura) para a ficha mudar, e é o app dele que
  grava a ficha. Funções: `send_to_dm` (quem fala pelo personagem — dono ou acesso
  temporário —, só com o encontro mostrado aos jogadores), `send_to_player` (o dono
  do encontro, mestre da campanha), `resolve_combat_message` (quem recebe),
  `withdraw_combat_message` (quem mandou, enquanto pendente); até 20 pendentes por
  personagem. Leem o mestre e quem fala pelo personagem; no Realtime.
- **Aceitar as mudanças do mestre** (`20261015150000_aceitar_mudancas_do_mestre.sql`,
  2026-10-15): `user_preferences.accept_dm_changes` (padrão falso). Ligado, o app do
  jogador aceita sozinho o que o mestre manda ao personagem e destaca a mudança na
  ficha; desligado, o jogador aceita ou recusa cada uma.
- **Admin e imagens do site** (`20261103094627_admin_e_imagens_do_site.sql`,
  2026-11-03): `app_admin` (lista de e-mails, sem acesso pela API; começa com
  fernando.hreis@gmail.com) e `is_admin()`, que confere o e-mail **confirmado**
  da conta logada. Imagens trocáveis navegando pelo app (personagens do The
  Forge; depois o Grimório e o Monstrous Manual) no bucket **público**
  `site-images` (só WebP, até 5 MB, caminho `<slot>/<uuid>.webp`): todos leem,
  inclusive sem login; só o admin envia. `site_image_version` guarda as versões
  de cada slot (`forge/race-dwarf-male`, `monster/<id>`…), numeradas, uma atual
  por slot; todos leem, e só se grava por `add_site_image_version` (registra o
  arquivo já enviado como a versão seguinte e a torna atual) e
  `set_current_site_image` (volta a uma versão anterior), do admin ou da chave
  `service_role` (script que sobe as imagens do repo da web como versão 1).
  Decisão do usuário: nenhuma versão é apagada, nunca. A web converte para WebP
  e ajusta o tamanho antes de enviar; sem versão no banco, usa o arquivo do
  repo.
- **Imagens do site fora do Supabase Storage** (`20261104205322_imagens_do_site_fora_do_storage.sql`,
  2026-11-04; desenho em `docs/imagens-fora-do-supabase.md`): os arquivos passam
  a viver num bucket S3 privado atrás do CloudFront; `site_image_version.storage_path`
  segue relativo (`<slot>/<uuid>.webp`), igual nos dois. `add_site_image_version`
  deixa de conferir `storage.objects` e mantém a checagem de permissão, a da pasta
  do slot e o lock por slot. Quem confere que o arquivo chegou (existe, `image/webp`,
  até 5 MB, dentro da pasta do slot) é a Edge Function `site-image-upload` (ação
  `finalize`, por HEAD no S3), que chama a RPC com o JWT do admin, então
  `uploaded_by` continua certo e a `service_role` não participa. A ação `presign`
  devolve uma URL de PUT assinada por 5 minutos (tipo, tamanho e `If-None-Match: *`
  presos). O bucket `site-images` do Supabase e suas políticas ficam intactos como
  backup. Arquivo enviado e recusado no `finalize` fica órfão no S3 (a credencial
  não apaga); é inofensivo. Infra AWS: `infra/site-images/`.
- **Arquivos:** bucket privado `attachments`, com um caminho por usuário
  (`<user_id>/<sha256>`).
- **Encontros e campanha ativa** (`20261012120000_encontros_e_campanha_ativa.sql`,
  2026-10-12): tabela `encounter` (o JSON do encontro da web em `data`; `name` e
  `ended` gerados) com as mesmas regras das outras; em `user_preferences`,
  `dm_active_campaign_id` + `dm_active_one_shot` (uma campanha ativa por conta,
  decisão do usuário) e `combat_settings`. Sem login, a web continua guardando
  encontros e campanha ativa só no aparelho.
- **Acesso explícito à API** (`20261005150000_acesso_explicito.sql`). O projeto na
  nuvem foi criado com "expose new tables" desligado. Só o usuário logado tem
  acesso: SELECT, INSERT e UPDATE nas tabelas da Fase 1, e SELECT e INSERT em
  `attachment`. Ninguém tem DELETE. O anônimo não acessa nada. A migração revoga
  antes os acessos automáticos do ambiente local, para o CI se comportar como a
  nuvem.

## 5. O que muda no formato do personagem

| Campo | No servidor | Motivo |
|---|---|---|
| `spellSheets` | Vira linhas de `spell_sheet` | Cresce um item por dia de jogo e é editado durante a partida; separado, não conflita com a ficha |
| `portraitImageData` | Vira `attachment` | Binário |
| `lastChangedField`, `recentAutoChanges` | **Não sincroniza** (fica no aparelho) | Estado visual de destaque, não dado do personagem (item D do inventário). Recomendação |
| `lastAppliedLevel`, `lastAppliedAbilities`, `lastAppliedClass` | Sincroniza | Base da janela de consequências; precisa ser igual em todos os aparelhos |
| `spellSlotAllotments` | Sincroniza como está | Legado, mantido para decodificar fichas antigas |
| Todo o resto | `data jsonb` | Mesmo `Codable` de hoje |

`favoriteSpellIDs` existe também em `PlayerCharacter`, mas só como campo legado de
migração (hoje as favoritas são globais, em `CharacterLibrary`). No servidor, só em
`user_preferences`.

## 6. Sincronização

### 6.1 Fluxo
1. **Enviar (push):** o aparelho manda os registros alterados localmente desde o
   último envio, cada um com o `version` em que se baseou (`base_version`).
2. **Servidor:** se `base_version` == `version` atual, aceita, incrementa `version`,
   carimba `updated_at`/`change_seq`. Se não, é um **conflito** (§6.3).
3. **Receber (pull):** "me dê tudo com `change_seq` > meu cursor" e o aparelho aplica
   no `library.json` local. Inclui as exclusões marcadas (tombstones).
4. **Quando:** ao abrir o app, ao voltar para o primeiro plano, a cada N minutos com o
   app aberto e manualmente (botão "Sync"). Tempo real (§9, Fase 3) é opcional.

**Contrato de envio (Fase 1):**
- **Registro novo:** `INSERT` (POST).
- **Registro que o servidor já tem:** `UPDATE` (PATCH `?id=eq.<id>`), **sempre**
  levando o `version` conhecido.
- **Não usar upsert** (`ON CONFLICT DO UPDATE`): o trigger de inserção roda antes e
  apaga a versão-base, e o conflito deixaria de ser detectado.
- **Ordem de envio**, por causa das chaves estrangeiras: `campaign` → `session` →
  `character` → `spell_sheet` → `notebook_entry`; `encounter` depois de `campaign`.
- **Pull:** `GET` de cada tabela com `change_seq=gt.<cursor>`, ordenado por
  `change_seq`. Como duas transações podem terminar fora de ordem, o cliente puxa com
  uma pequena margem abaixo do cursor e aplica de forma idempotente (por `id` +
  `version`).

### 6.2 O que o app precisa guardar por registro
`version` conhecida do servidor e um marcador de "alterado localmente desde o último
envio". Fica num arquivo de metadados de sincronização ao lado do `library.json`, sem
mexer no formato dele.

### 6.3 Regra de conflito
**A última gravação vence, por registro, sem perder a versão substituída.**
- Quando o push chega com `base_version` antiga, o servidor aceita mesmo assim, guarda
  a versão substituída em `record_history` e devolve um aviso de conflito.
- O app mostra um aviso discreto, do tipo "esta folha foi editada em outro aparelho;
  versão anterior guardada", com opção de restaurar.
- **Por que não juntar campo a campo:** a ficha é editada quase sempre por uma pessoa,
  num aparelho de cada vez. Conflito real é raro, e um merge automático errado numa
  ficha de RPG é pior do que um aviso.
- **Onde o conflito é mais provável: a ficha durante a sessão.** Com o mestre podendo
  editar fichas e o acesso temporário, até três pessoas podem mexer na mesma ficha.
  Proposta: além do histórico, mostrar **"fulano está editando esta ficha"** (presença,
  Fase 3) e, ao conceder acesso temporário, avisar o dono. O caderno, privado por
  autor, não tem conflito entre pessoas.

### 6.4 Exclusões
Nunca apagar a linha: marcar `deleted_at`. O pull leva a marcação aos outros
aparelhos. Uma limpeza periódica remove de verdade as marcações com mais de N meses.

### 6.5 Binários
1. O app calcula o SHA-256 do arquivo.
2. Pergunta se o servidor já tem esse hash; se não, envia.
3. Só depois envia o registro que aponta para o anexo.

Como o mesmo conteúdo gera o mesmo hash, nada é enviado duas vezes.

Limites sugeridos:
- retrato: o app já reduz e comprime em JPEG;
- desenho e tinta: o tamanho do `PKDrawing`. Medir antes de fixar um limite.

### 6.6 Versão de formato
- Cada registro carrega `schema_version`.
- Um aparelho que recebe um registro de versão **maior** do que sabe ler deixa aquele
  registro só para leitura. É a mesma lógica do `isReadOnly` que o `library.json`
  já tem desde a v1.99.2.
- Ao mudar um formato, a migração roda no aparelho que lê o registro, como já é feito
  hoje no `load()`.

### 6.7 Primeira conexão (migração do `library.json`)
- No primeiro login, o app envia tudo o que tem localmente como propriedade do
  usuário, mantendo os mesmos UUIDs.
- Campanhas viram campanhas do usuário, com ele como `owner`.
- **Dois aparelhos com bibliotecas diferentes do mesmo usuário:** como os UUIDs não
  colidem, as duas bibliotecas simplesmente se somam.

## 7. Dados de referência

- Ficam como arquivos estáticos versionados, por exemplo `data/v2026.10.05/*.json`,
  servidos por CDN e validados pelos schemas do repo `thac0berry-data`.
- O app continua com a sua cópia embutida. Baixar atualizações sem atualizar o app é
  uma melhoria opcional, para depois.
- O servidor não precisa importar esses dados para o banco, a menos que alguma
  consulta no servidor precise deles, o que hoje não acontece.

## 8. Decisões (2026-10-05)

| # | Pergunta | Decisão |
|---|---|---|
| Q1 | Papel de Mestre? | **Sim.** O mestre edita as fichas dos jogadores e concede **acesso temporário** à ficha de um jogador para outro (quem faltou à sessão). Ver `character_grant`. |
| Q2 | O que um jogador vê dos outros? | **Resumo** (nome, classe, nível, PV). Com acesso temporário, ficha completa com edição. |
| Q3 | Caderno | **Individual:** as anotações são do jogador; só ele lê e escreve, nem o mestre lê. **Futuro:** anotações "públicas" para a campanha (ver nota em `notebook_entry`). |
| Q4 | Entrar numa campanha | Código curto de convite, que o mestre gera e pode revogar *(sugestão aceita)*. |
| Q5 | Login | **Google + Entrar com Apple.** O app vai para a App Store, e a regra 4.8 da Apple exige "Entrar com Apple" quando há login social. No iPad: Google via `ASWebAuthenticationSession` e Apple via `AuthenticationServices`, os dois frameworks do sistema, sem biblioteca externa. Supabase, Cognito e similares aceitam os dois provedores. |
| Q6 | Web offline? | Não, no início *(sugestão aceita)*. |
| Q7 | Sandbox sincroniza? | Sim *(sugestão aceita)*. |

## 9. Fases sugeridas

1. **Fase 1: backup e sincronização pessoal.** Um usuário, seus aparelhos e a web.
   Sem compartilhamento. Entra `user`, `user_preferences`, `character`, `spell_sheet`,
   `campaign`, `session`, `notebook_entry` e `attachment`, tudo dono = usuário. Já
   resolve "não perder personagens ao trocar de versão no Playgrounds".
2. **Fase 2: campanha compartilhada.** `campaign_member` (mestre e jogadores),
   convites, permissões por campanha, resumo dos personagens dos outros e acesso
   temporário (`character_grant`).
3. **Fase 3 (opcional): tempo real.** Mudanças aparecem durante a sessão sem precisar
   de "Sync" (Supabase Realtime, WebSocket).

## 10. O que muda no app iPad (quando for implementar)

Nada disso é para agora. Fica como lista de impacto:
- **Metadados de sincronização** por registro, num arquivo separado (§6.2). O
  `library.json` não muda de formato.
- **Binários fora do JSON:** passar a gravar retrato, desenho e tinta como arquivos
  locais referenciados por hash. Isso é mudança de formato: `schemaVersion` 2, com
  migração em `load()` e plano aprovado (CLAUDE.md do `thac0berry-ipad`, seção 5).
- **Camada de rede por HTTP com `URLSession`**, sem biblioteca externa, para não
  arriscar o build do Playgrounds. Antes de tudo, fazer o teste mínimo de rede já
  previsto no backlog.
- **Tela de conta:** login, status do sync e botão "Sync".
- **Aviso de conflito com "restaurar versão anterior"** (§6.3).

## 11. Riscos e pontos em aberto

- **Tamanho dos desenhos:** sem medir os `PKDrawing` reais, não dá para estimar custo
  de armazenamento. Medir numa biblioteca real antes da Fase 1.
- **Campos com texto livre que referenciam outros dados por nome,** como `kit` (guarda
  o nome do kit, não o id). Funciona igual no servidor, mas é frágil se um nome mudar.
  Candidato a virar id numa migração futura.
- **Relógio:** tudo que decide ordem de sincronização usa hora ou sequência do
  servidor. As datas de domínio (data da sessão, do dia de magia) continuam vindo do
  aparelho, como hoje.
- **Plano gratuito do Supabase pausa após 7 dias sem uso** (ver análise de backend). O
  app offline-first não quebra com isso, só deixa de sincronizar até o projeto ser
  reativado.

## 12. Consequências de ir para a App Store

A publicação foi decidida em 2026-10-05. Ela traz itens que não existiam no fluxo atual
(só Playgrounds):
- **Apple Developer Program** (US$ 99/ano), necessário para publicar e para
  "Entrar com Apple".
- **Ícone do app é obrigatório na loja.** O ícone hoje está fora do projeto por
  suspeita de derrubar o build no Playgrounds (CLAUDE.md do `thac0berry-ipad`, seção 3). Antes de publicar,
  isso precisa ser resolvido, de preferência com acesso a um Mac/Xcode, ou
  configurando o ícone pela tela de ajustes do próprio Playgrounds.
- **"Entrar com Apple" exige a capability correspondente no app.** É preciso confirmar
  se o Swift Playgrounds permite ativá-la; se não permitir, isso vira mais um motivo
  para um Mac.
- **Política de privacidade e exclusão de conta:** a loja exige uma URL de privacidade e
  uma forma de o usuário apagar a própria conta dentro do app. Entra no escopo da
  Fase 1.
