-- Cofre 60 · prêmios configuráveis + tela de administração
-- Um prêmio ativo por vez. Cada voucher guarda uma cópia do prêmio que a pessoa ganhou.

-- ============ PRÊMIOS ============
create table if not exists cofre60.premios (
  id uuid primary key default gen_random_uuid(),
  titulo text not null check (char_length(titulo) between 3 and 80),
  tipo text not null default 'desconto' check (tipo in ('desconto','desconto_produto','brinde','outro')),
  descricao text not null default '' check (char_length(descricao) <= 300),
  regras text not null default '' check (char_length(regras) <= 400),
  validade_dias integer check (validade_dias is null or validade_dias between 1 and 365),
  instrucao_resgate text not null default 'Mostre esta mensagem na recepção da unidade.' check (char_length(instrucao_resgate) <= 200),
  ativo boolean not null default false,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);
create unique index if not exists premios_um_ativo on cofre60.premios(ativo) where ativo;
alter table cofre60.premios enable row level security;

insert into cofre60.premios (titulo, tipo, descricao, regras, validade_dias, ativo)
select '10% de desconto', 'desconto', 'Em uma missão do 60 Minutos Escape Game.', c.regras, c.validade_dias, true
from cofre60.config c
where not exists (select 1 from cofre60.premios);

-- ============ VOUCHERS GUARDAM O PRÊMIO ============
alter table cofre60.vouchers add column if not exists premio_id uuid references cofre60.premios(id);
alter table cofre60.vouchers add column if not exists premio_titulo text;
alter table cofre60.vouchers add column if not exists premio_descricao text;
alter table cofre60.vouchers add column if not exists instrucao_resgate text;
alter table cofre60.vouchers alter column desconto drop not null;
alter table cofre60.vouchers alter column desconto drop default;
alter table cofre60.vouchers alter column validade drop not null;

update cofre60.vouchers v set premio_id = p.id, premio_titulo = p.titulo, premio_descricao = p.descricao,
  instrucao_resgate = p.instrucao_resgate
from cofre60.premios p where v.premio_id is null and p.titulo = '10% de desconto';

-- 1 voucher ativo por número EM CADA PRÊMIO (um prêmio novo pode ser ganho de novo)
drop index if exists cofre60.vouchers_um_por_telefone;
create unique index if not exists vouchers_um_por_telefone_premio
  on cofre60.vouchers(telefone, premio_id) where status <> 'cancelado';
create index if not exists vouchers_premio_idx on cofre60.vouchers(premio_id);

-- ============ SENHA DE ADMIN ============
alter table cofre60.config add column if not exists senha_hash text;
create table if not exists cofre60.admin_tentativas (
  id bigint generated always as identity primary key,
  ok boolean not null,
  em timestamptz not null default now()
);
alter table cofre60.admin_tentativas enable row level security;

-- Devolve null se a senha confere; senão o código do erro (sem exception, para a tentativa ficar registrada)
create or replace function cofre60._admin_check(p_senha text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare v_hash text; v_falhas int;
begin
  select count(*) into v_falhas from cofre60.admin_tentativas where not ok and em > now() - interval '15 minutes';
  if v_falhas >= 10 then return 'muitas_tentativas'; end if;
  select senha_hash into v_hash from cofre60.config limit 1;
  if v_hash is not null and v_hash = extensions.crypt(coalesce(p_senha, ''), v_hash) then
    return null;
  end if;
  insert into cofre60.admin_tentativas (ok) values (false);
  return 'senha_incorreta';
end $$;
revoke all on function cofre60._admin_check(text) from public, anon, authenticated;

-- ============ FUNÇÕES PÚBLICAS DO JOGO ============

-- Prêmio da vez (null = cofre fechado)
create or replace function public.cofre60_premio_atual()
returns jsonb
language sql security definer set search_path = ''
as $$
  select jsonb_build_object('id', id, 'titulo', titulo, 'tipo', tipo, 'descricao', descricao,
    'regras', regras, 'validade_dias', validade_dias, 'instrucao_resgate', instrucao_resgate)
  from cofre60.premios where ativo limit 1;
$$;

create or replace function public.cofre60_emitir_voucher(p_lead uuid, p_telefone text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_lead cofre60.leads%rowtype; v_outro uuid; v_v cofre60.vouchers%rowtype; v_p cofre60.premios%rowtype;
  v_cod text; v_abc text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; i int;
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
  select * into v_p from cofre60.premios where ativo limit 1;
  if not found then raise exception 'sem_premio' using errcode = 'P0001'; end if;

  select * into v_v from cofre60.vouchers where telefone = p_telefone and premio_id = v_p.id and status <> 'cancelado' limit 1;
  if not found then
    if p_telefone <> v_lead.telefone then
      select id into v_outro from cofre60.leads where telefone = p_telefone;
      if v_outro is null then
        update cofre60.leads set telefone = p_telefone, atualizado_em = now() where id = p_lead;
      end if;
    end if;
    loop
      v_cod := 'C60-';
      for i in 1..6 loop
        v_cod := v_cod || substr(v_abc, 1 + floor(random() * 32)::int, 1);
        if i = 3 then v_cod := v_cod || '-'; end if;
      end loop;
      exit when not exists (select 1 from cofre60.vouchers where codigo = v_cod);
    end loop;
    insert into cofre60.vouchers (lead_id, telefone, telefone_cadastro, numero_corrigido, codigo, validade, regras,
        premio_id, premio_titulo, premio_descricao, instrucao_resgate)
    values (p_lead, p_telefone, v_lead.telefone, p_telefone <> v_lead.telefone, v_cod,
        case when v_p.validade_dias is null then null else (now() at time zone 'America/Sao_Paulo')::date + v_p.validade_dias end,
        v_p.regras, v_p.id, v_p.titulo, v_p.descricao, v_p.instrucao_resgate)
    returning * into v_v;
    return jsonb_build_object('codigo', v_v.codigo, 'validade', to_char(v_v.validade,'DD/MM/YYYY'), 'telefone', v_v.telefone,
      'titulo', v_v.premio_titulo, 'descricao', v_v.premio_descricao, 'regras', v_v.regras,
      'instrucao_resgate', v_v.instrucao_resgate, 'ja_existia', false);
  end if;
  return jsonb_build_object('codigo', v_v.codigo, 'validade', to_char(v_v.validade,'DD/MM/YYYY'), 'telefone', v_v.telefone,
    'titulo', v_v.premio_titulo, 'descricao', v_v.premio_descricao, 'regras', v_v.regras,
    'instrucao_resgate', v_v.instrucao_resgate, 'ja_existia', true);
end $$;

-- ============ FUNÇÕES INTERNAS (automação e recepção) ============
drop function if exists public.cofre60_vouchers_pendentes(integer);
create function public.cofre60_vouchers_pendentes(p_limite integer default 50)
returns table (voucher_id uuid, nome text, telefone text, codigo text, premio text, descricao text,
               validade text, regras text, instrucao_resgate text, tentativas integer)
language sql security definer set search_path = ''
as $$
  select v.id, l.nome, v.telefone, v.codigo, v.premio_titulo, v.premio_descricao,
         coalesce(to_char(v.validade,'DD/MM/YYYY'), ''), v.regras, v.instrucao_resgate, v.tentativas_envio
  from cofre60.vouchers v join cofre60.leads l on l.id = v.lead_id
  where v.status = 'pendente' and l.opt_out_em is null and v.tentativas_envio < 5
  order by v.atualizado_em limit greatest(1, least(p_limite, 500));
$$;

create or replace function public.cofre60_consultar_voucher(p_codigo text)
returns jsonb
language sql security definer set search_path = ''
as $$
  select jsonb_build_object('codigo', v.codigo, 'nome', l.nome || ' ' || l.sobrenome, 'telefone', v.telefone,
    'premio', v.premio_titulo, 'validade', to_char(v.validade,'DD/MM/YYYY'), 'status', v.status,
    'vencido', coalesce(v.validade < (now() at time zone 'America/Sao_Paulo')::date, false),
    'usado_em', v.usado_em, 'usado_unidade', v.usado_unidade)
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
    and (validade is null or validade >= (now() at time zone 'America/Sao_Paulo')::date);
  get diagnostics n = row_count;
  return n > 0;
end $$;

-- ============ FUNÇÕES DE ADMIN (senha) ============
create or replace function public.cofre60_admin_entrar(p_senha text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare e text := cofre60._admin_check(p_senha);
begin
  if e is not null then return jsonb_build_object('erro', e); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.cofre60_admin_listar(p_senha text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare e text := cofre60._admin_check(p_senha);
begin
  if e is not null then return jsonb_build_object('erro', e); end if;
  return jsonb_build_object(
    'premios', coalesce((select jsonb_agg(jsonb_build_object(
        'id', p.id, 'titulo', p.titulo, 'tipo', p.tipo, 'descricao', p.descricao, 'regras', p.regras,
        'validade_dias', p.validade_dias, 'instrucao_resgate', p.instrucao_resgate, 'ativo', p.ativo,
        'criado_em', p.criado_em,
        'emitidos', (select count(*) from cofre60.vouchers v where v.premio_id = p.id and v.status <> 'cancelado'),
        'enviados', (select count(*) from cofre60.vouchers v where v.premio_id = p.id and v.status in ('enviado','usado')),
        'usados',   (select count(*) from cofre60.vouchers v where v.premio_id = p.id and v.status = 'usado'))
      order by p.ativo desc, p.criado_em desc) from cofre60.premios p), '[]'::jsonb),
    'resumo', jsonb_build_object(
      'leads', (select count(*) from cofre60.leads),
      'leads_ativos', (select count(*) from cofre60.leads where opt_out_em is null),
      'partidas', (select count(*) from cofre60.partidas),
      'vouchers', (select count(*) from cofre60.vouchers where status <> 'cancelado')));
end $$;

create or replace function public.cofre60_admin_salvar_premio(p_senha text, p jsonb)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare e text := cofre60._admin_check(p_senha); v_id uuid; v_val int;
begin
  if e is not null then return jsonb_build_object('erro', e); end if;
  if char_length(trim(coalesce(p->>'titulo',''))) < 3 then return jsonb_build_object('erro','titulo_curto'); end if;
  v_val := nullif(p->>'validade_dias','')::int;
  if (p->>'id') is null or (p->>'id') = '' then
    insert into cofre60.premios (titulo, tipo, descricao, regras, validade_dias, instrucao_resgate)
    values (trim(p->>'titulo'), coalesce(nullif(p->>'tipo',''),'outro'), trim(coalesce(p->>'descricao','')),
      trim(coalesce(p->>'regras','')), v_val,
      coalesce(nullif(trim(p->>'instrucao_resgate'),''), 'Mostre esta mensagem na recepção da unidade.'))
    returning id into v_id;
  else
    update cofre60.premios set titulo = trim(p->>'titulo'), tipo = coalesce(nullif(p->>'tipo',''),'outro'),
      descricao = trim(coalesce(p->>'descricao','')), regras = trim(coalesce(p->>'regras','')), validade_dias = v_val,
      instrucao_resgate = coalesce(nullif(trim(p->>'instrucao_resgate'),''), 'Mostre esta mensagem na recepção da unidade.'),
      atualizado_em = now()
    where id = (p->>'id')::uuid returning id into v_id;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
exception when check_violation or invalid_text_representation then
  return jsonb_build_object('erro', 'dados_invalidos');
end $$;

-- p_id null = pausar o cofre (nenhum prêmio ativo)
create or replace function public.cofre60_admin_ativar_premio(p_senha text, p_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare e text := cofre60._admin_check(p_senha);
begin
  if e is not null then return jsonb_build_object('erro', e); end if;
  update cofre60.premios set ativo = false, atualizado_em = now() where ativo;
  if p_id is not null then
    update cofre60.premios set ativo = true, atualizado_em = now() where id = p_id;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.cofre60_admin_trocar_senha(p_senha text, p_nova text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare e text := cofre60._admin_check(p_senha);
begin
  if e is not null then return jsonb_build_object('erro', e); end if;
  if char_length(coalesce(p_nova,'')) < 8 then return jsonb_build_object('erro','senha_curta'); end if;
  update cofre60.config set senha_hash = extensions.crypt(p_nova, extensions.gen_salt('bf'));
  return jsonb_build_object('ok', true);
end $$;

-- configuração antiga do prêmio agora mora em cofre60.premios
alter table cofre60.config drop column if exists desconto;
alter table cofre60.config drop column if exists validade_dias;
alter table cofre60.config drop column if exists regras;

-- ============ PERMISSÕES ============
revoke execute on function public.cofre60_premio_atual(), public.cofre60_vouchers_pendentes(integer),
  public.cofre60_admin_entrar(text), public.cofre60_admin_listar(text), public.cofre60_admin_salvar_premio(text,jsonb),
  public.cofre60_admin_ativar_premio(text,uuid), public.cofre60_admin_trocar_senha(text,text)
from public, anon, authenticated;
grant execute on function public.cofre60_premio_atual(), public.cofre60_admin_entrar(text), public.cofre60_admin_listar(text),
  public.cofre60_admin_salvar_premio(text,jsonb), public.cofre60_admin_ativar_premio(text,uuid),
  public.cofre60_admin_trocar_senha(text,text)
to anon;
grant execute on function public.cofre60_vouchers_pendentes(integer) to service_role;
