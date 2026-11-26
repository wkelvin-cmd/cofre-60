-- Cofre 60 · cadastro sem confirmação de idade + troca de número antes de jogar

-- 1) Confirmação de idade deixa de ser obrigatória (cadastros antigos mantêm o "true" que declararam)
alter table cofre60.leads drop constraint if exists leads_declarou_12_ou_mais_check;
alter table cofre60.leads alter column declarou_12_ou_mais drop not null;

create or replace function public.cofre60_cadastrar(p jsonb)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_id uuid; v_tel text := p->>'telefone';
begin
  if coalesce((p->>'consentimento_whatsapp')::boolean, false) is not true then
    raise exception 'consentimento_obrigatorio' using errcode = 'P0001';
  end if;
  if v_tel is null or v_tel !~ '^\+55[1-9][0-9]9?[0-9]{8}$' then
    raise exception 'telefone_invalido' using errcode = 'P0001';
  end if;

  insert into cofre60.leads as l (nome, sobrenome, telefone, consentimento_whatsapp, texto_consentimento,
      versao_consentimento, declarou_12_ou_mais, origem, dispositivo)
  values (trim(p->>'nome'), trim(p->>'sobrenome'), v_tel, true, coalesce(p->>'texto_consentimento',''),
      coalesce(p->>'versao_consentimento',''), null, coalesce(p->'origem','{}'::jsonb), left(p->>'dispositivo', 400))
  on conflict (telefone) do update set
      nome = excluded.nome, sobrenome = excluded.sobrenome,
      consentimento_whatsapp = true, texto_consentimento = excluded.texto_consentimento,
      versao_consentimento = excluded.versao_consentimento, consentido_em = now(),
      opt_out_em = null, atualizado_em = now()
  returning id into v_id;
  return v_id;
end $$;

-- 2) Corrigir o número logo depois do cadastro.
-- Se o número novo já tem cadastro, passa a usar aquele e apaga o cadastro digitado errado
-- (desde que ainda não tenha partida nem prêmio). Devolve o id do cadastro que vale.
create or replace function public.cofre60_alterar_telefone(p_lead uuid, p_telefone text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare v_lead cofre60.leads%rowtype; v_outro uuid;
begin
  select * into v_lead from cofre60.leads where id = p_lead;
  if not found then raise exception 'lead_inexistente' using errcode = 'P0001'; end if;
  if p_telefone is null or p_telefone !~ '^\+55[1-9][0-9]9?[0-9]{8}$' then
    raise exception 'telefone_invalido' using errcode = 'P0001';
  end if;
  if p_telefone = v_lead.telefone then return p_lead; end if;

  select id into v_outro from cofre60.leads where telefone = p_telefone;
  if v_outro is null then
    update cofre60.leads set telefone = p_telefone, consentido_em = now(), atualizado_em = now() where id = p_lead;
    return p_lead;
  end if;

  update cofre60.leads set nome = v_lead.nome, sobrenome = v_lead.sobrenome, consentimento_whatsapp = true,
    texto_consentimento = v_lead.texto_consentimento, versao_consentimento = v_lead.versao_consentimento,
    consentido_em = now(), opt_out_em = null, atualizado_em = now()
  where id = v_outro;
  delete from cofre60.leads l where l.id = p_lead
    and not exists (select 1 from cofre60.partidas where lead_id = p_lead)
    and not exists (select 1 from cofre60.vouchers where lead_id = p_lead);
  return v_outro;
end $$;

revoke execute on function public.cofre60_alterar_telefone(uuid, text) from public, anon, authenticated;
grant execute on function public.cofre60_alterar_telefone(uuid, text) to anon;
