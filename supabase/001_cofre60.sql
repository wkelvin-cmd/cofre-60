-- Cofre 60 · banco de leads, partidas e vouchers
-- Tudo fica no schema "cofre60", que NÃO é exposto pela API.
-- O site só conversa com o banco por funções públicas (RPC) com regras próprias.

create schema if not exists cofre60;
revoke all on schema cofre60 from public, anon, authenticated;

-- ============ TABELAS ============
create table if not exists cofre60.leads (
  id uuid primary key default gen_random_uuid(),
  nome text not null check (char_length(nome) between 2 and 60),
  sobrenome text not null check (char_length(sobrenome) between 2 and 80),
  telefone text not null unique check (telefone ~ '^\+55[1-9][0-9]9?[0-9]{8}$'),
  consentimento_whatsapp boolean not null check (consentimento_whatsapp),
  texto_consentimento text not null,
  versao_consentimento text not null,
  declarou_12_ou_mais boolean not null check (declarou_12_ou_mais),
  consentido_em timestamptz not null default now(),
  opt_out_em timestamptz,
  origem jsonb not null default '{}'::jsonb,
  dispositivo text,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);

create table if not exists cofre60.partidas (
  id uuid primary key default gen_random_uuid(),
  lead_id uuid not null references cofre60.leads(id) on delete cascade,
  cofre integer not null,
  cadeados text[] not null default '{}',
  tempo_seg integer not null check (tempo_seg between 0 and 36000),
  dicas integer not null default 0 check (dicas between 0 and 50),
  criado_em timestamptz not null default now()
);
create index if not exists partidas_lead_idx on cofre60.partidas(lead_id);

create table if not exists cofre60.vouchers (
  id uuid primary key default gen_random_uuid(),
  lead_id uuid not null references cofre60.leads(id) on delete cascade,
  telefone text not null check (telefone ~ '^\+55[1-9][0-9]9?[0-9]{8}$'),
  telefone_cadastro text,
  numero_corrigido boolean not null default false,
  codigo text not null unique,
  desconto integer not null default 10,
  validade date not null,
  regras text not null,
  status text not null default 'pendente'
    check (status in ('pendente','enviado','falhou','usado','cancelado')),
  tentativas_envio integer not null default 0,
  ultimo_erro text,
  enviado_em timestamptz,
  usado_em timestamptz,
  usado_unidade text,
  cancelado_motivo text,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);
-- 1 voucher ativo por número de WhatsApp
create unique index if not exists vouchers_um_por_telefone
  on cofre60.vouchers(telefone) where status <> 'cancelado';
create index if not exists vouchers_status_idx on cofre60.vouchers(status);
create index if not exists vouchers_lead_idx on cofre60.vouchers(lead_id);

alter table cofre60.leads enable row level security;
alter table cofre60.partidas enable row level security;
alter table cofre60.vouchers enable row level security;

-- ============ CONFIGURAÇÃO DO VOUCHER ============
create table if not exists cofre60.config (
  id boolean primary key default true check (id),
  desconto integer not null default 10,
  validade_dias integer not null default 30,
  regras text not null default 'Válido de segunda a sexta, exceto feriados. Não acumula com outras ofertas.',
  max_cancelamentos_por_lead integer not null default 2
);
insert into cofre60.config default values on conflict do nothing;
alter table cofre60.config enable row level security;

-- ============ FUNÇÕES PÚBLICAS (site) ============

-- Cadastro: exige consentimento de WhatsApp e confirmação de idade.
create or replace function public.cofre60_cadastrar(p jsonb)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_id uuid; v_tel text := p->>'telefone';
begin
  if coalesce((p->>'consentimento_whatsapp')::boolean, false) is not true then
    raise exception 'consentimento_obrigatorio' using errcode = 'P0001';
  end if;
  if coalesce((p->>'declarou_12_ou_mais')::boolean, false) is not true then
    raise exception 'idade_obrigatoria' using errcode = 'P0001';
  end if;
  if v_tel is null or v_tel !~ '^\+55[1-9][0-9]9?[0-9]{8}$' then
    raise exception 'telefone_invalido' using errcode = 'P0001';
  end if;

  insert into cofre60.leads as l (nome, sobrenome, telefone, consentimento_whatsapp, texto_consentimento,
      versao_consentimento, declarou_12_ou_mais, origem, dispositivo)
  values (trim(p->>'nome'), trim(p->>'sobrenome'), v_tel, true, coalesce(p->>'texto_consentimento',''),
      coalesce(p->>'versao_consentimento',''), true, coalesce(p->'origem','{}'::jsonb), left(p->>'dispositivo', 400))
  on conflict (telefone) do update set
      nome = excluded.nome, sobrenome = excluded.sobrenome,
      consentimento_whatsapp = true, texto_consentimento = excluded.texto_consentimento,
      versao_consentimento = excluded.versao_consentimento, consentido_em = now(),
      opt_out_em = null, atualizado_em = now()
  returning id into v_id;
  return v_id;
end $$;

-- Registro de partida concluída.
create or replace function public.cofre60_partida(p_lead uuid, p_cofre integer, p_cadeados text[], p_tempo integer, p_dicas integer)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (select 1 from cofre60.leads where id = p_lead) then
    raise exception 'lead_inexistente' using errcode = 'P0001';
  end if;
  insert into cofre60.partidas (lead_id, cofre, cadeados, tempo_seg, dicas)
  values (p_lead, p_cofre, coalesce(p_cadeados[1:5], '{}'), greatest(0, least(p_tempo, 36000)), greatest(0, least(p_dicas, 50)));
end $$;

-- Emite (ou devolve) o voucher do número confirmado ou corrigido.
create or replace function public.cofre60_emitir_voucher(p_lead uuid, p_telefone text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_lead cofre60.leads%rowtype; v_outro uuid; v_v cofre60.vouchers%rowtype;
  v_cfg cofre60.config%rowtype; v_cod text; v_abc text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; i int;
begin
  select * into v_lead from cofre60.leads where id = p_lead;
  if not found then raise exception 'lead_inexistente' using errcode = 'P0001'; end if;
  if v_lead.opt_out_em is not null or not v_lead.consentimento_whatsapp then
    raise exception 'sem_consentimento' using errcode = 'P0001';
  end if;
  if p_telefone !~ '^\+55[1-9][0-9]9?[0-9]{8}$' then
    raise exception 'telefone_invalido' using errcode = 'P0001';
  end if;
  if not exists (select 1 from cofre60.partidas where lead_id = p_lead) then
    raise exception 'cofre_nao_aberto' using errcode = 'P0001';
  end if;

  -- já existe voucher ativo para este número? devolve o mesmo
  select * into v_v from cofre60.vouchers where telefone = p_telefone and status <> 'cancelado' limit 1;
  if found then
    return jsonb_build_object('codigo', v_v.codigo, 'validade', to_char(v_v.validade,'DD/MM/YYYY'),
      'telefone', v_v.telefone, 'desconto', v_v.desconto, 'regras', v_v.regras, 'ja_existia', true);
  end if;

  -- número corrigido: atualiza o cadastro (se o número já for de outro cadastro, não troca)
  if p_telefone <> v_lead.telefone then
    select id into v_outro from cofre60.leads where telefone = p_telefone;
    if v_outro is null then
      update cofre60.leads set telefone = p_telefone, atualizado_em = now() where id = p_lead;
    end if;
  end if;

  select * into v_cfg from cofre60.config limit 1;
  loop
    v_cod := 'C60-';
    for i in 1..6 loop
      v_cod := v_cod || substr(v_abc, 1 + floor(random() * 32)::int, 1);
      if i = 3 then v_cod := v_cod || '-'; end if;
    end loop;
    exit when not exists (select 1 from cofre60.vouchers where codigo = v_cod);
  end loop;

  insert into cofre60.vouchers (lead_id, telefone, telefone_cadastro, numero_corrigido, codigo, desconto, validade, regras)
  values (p_lead, p_telefone, v_lead.telefone, p_telefone <> v_lead.telefone, v_cod, v_cfg.desconto,
          (now() at time zone 'America/Sao_Paulo')::date + v_cfg.validade_dias, v_cfg.regras)
  returning * into v_v;

  return jsonb_build_object('codigo', v_v.codigo, 'validade', to_char(v_v.validade,'DD/MM/YYYY'),
    'telefone', v_v.telefone, 'desconto', v_v.desconto, 'regras', v_v.regras, 'ja_existia', false);
end $$;

-- Pede reenvio (no máximo 1 por minuto).
create or replace function public.cofre60_reenviar_voucher(p_lead uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare n int;
begin
  update cofre60.vouchers set status = 'pendente', atualizado_em = now()
  where lead_id = p_lead and status in ('pendente','enviado','falhou') and atualizado_em < now() - interval '60 seconds';
  get diagnostics n = row_count;
  return n > 0;
end $$;

-- Número errado: cancela o voucher ainda não usado para permitir enviar a outro número (limite por cadastro).
create or replace function public.cofre60_numero_errado(p_lead uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare n int; v_max int; v_feitos int;
begin
  select max_cancelamentos_por_lead into v_max from cofre60.config limit 1;
  select count(*) into v_feitos from cofre60.vouchers where lead_id = p_lead and status = 'cancelado';
  if v_feitos >= v_max then raise exception 'limite_correcoes' using errcode = 'P0001'; end if;
  update cofre60.vouchers set status = 'cancelado', cancelado_motivo = 'numero_errado', atualizado_em = now()
  where lead_id = p_lead and status in ('pendente','enviado','falhou');
  get diagnostics n = row_count;
  return n > 0;
end $$;

-- ============ FUNÇÕES INTERNAS (automação de WhatsApp e recepção) ============
-- Só a chave secreta (service_role) consegue chamar.

create or replace function public.cofre60_vouchers_pendentes(p_limite integer default 50)
returns table (voucher_id uuid, nome text, telefone text, codigo text, desconto integer, validade text, regras text, tentativas integer)
language sql security definer set search_path = ''
as $$
  select v.id, l.nome, v.telefone, v.codigo, v.desconto, to_char(v.validade,'DD/MM/YYYY'), v.regras, v.tentativas_envio
  from cofre60.vouchers v join cofre60.leads l on l.id = v.lead_id
  where v.status = 'pendente' and l.opt_out_em is null and v.tentativas_envio < 5
  order by v.atualizado_em limit greatest(1, least(p_limite, 500));
$$;

create or replace function public.cofre60_marcar_envio(p_voucher uuid, p_ok boolean, p_erro text default null)
returns void
language sql security definer set search_path = ''
as $$
  update cofre60.vouchers set
    status = case when p_ok then 'enviado' else 'falhou' end,
    enviado_em = case when p_ok then now() else enviado_em end,
    tentativas_envio = tentativas_envio + 1, ultimo_erro = p_erro, atualizado_em = now()
  where id = p_voucher;
$$;

create or replace function public.cofre60_consultar_voucher(p_codigo text)
returns jsonb
language sql security definer set search_path = ''
as $$
  select jsonb_build_object('codigo', v.codigo, 'nome', l.nome || ' ' || l.sobrenome, 'telefone', v.telefone,
    'desconto', v.desconto, 'validade', to_char(v.validade,'DD/MM/YYYY'), 'status', v.status,
    'vencido', v.validade < (now() at time zone 'America/Sao_Paulo')::date, 'usado_em', v.usado_em, 'usado_unidade', v.usado_unidade)
  from cofre60.vouchers v join cofre60.leads l on l.id = v.lead_id where v.codigo = upper(trim(p_codigo));
$$;

create or replace function public.cofre60_usar_voucher(p_codigo text, p_unidade text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare n int;
begin
  update cofre60.vouchers set status = 'usado', usado_em = now(), usado_unidade = p_unidade, atualizado_em = now()
  where codigo = upper(trim(p_codigo)) and status in ('pendente','enviado','falhou')
    and validade >= (now() at time zone 'America/Sao_Paulo')::date;
  get diagnostics n = row_count;
  return n > 0;
end $$;

create or replace function public.cofre60_opt_out(p_telefone text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare n int;
begin
  update cofre60.leads set opt_out_em = now(), atualizado_em = now()
  where telefone = p_telefone and opt_out_em is null;
  get diagnostics n = row_count;
  return n > 0;
end $$;

-- ============ PERMISSÕES ============
revoke execute on function
  public.cofre60_cadastrar(jsonb), public.cofre60_partida(uuid,integer,text[],integer,integer),
  public.cofre60_emitir_voucher(uuid,text), public.cofre60_reenviar_voucher(uuid), public.cofre60_numero_errado(uuid),
  public.cofre60_vouchers_pendentes(integer), public.cofre60_marcar_envio(uuid,boolean,text),
  public.cofre60_consultar_voucher(text), public.cofre60_usar_voucher(text,text), public.cofre60_opt_out(text)
from public, anon, authenticated;

grant execute on function
  public.cofre60_cadastrar(jsonb), public.cofre60_partida(uuid,integer,text[],integer,integer),
  public.cofre60_emitir_voucher(uuid,text), public.cofre60_reenviar_voucher(uuid), public.cofre60_numero_errado(uuid)
to anon, authenticated;

grant execute on function
  public.cofre60_vouchers_pendentes(integer), public.cofre60_marcar_envio(uuid,boolean,text),
  public.cofre60_consultar_voucher(text), public.cofre60_usar_voucher(text,text), public.cofre60_opt_out(text)
to service_role;
