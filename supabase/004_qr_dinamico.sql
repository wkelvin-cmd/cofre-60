-- Cofre 60 · QR Code dinâmico
-- O QR Code aponta sempre para o mesmo endereço fixo (função "qr" do Supabase).
-- O destino fica nesta tabela e pode ser trocado na tela de configuração sem reimprimir o QR.

create table if not exists cofre60.qr_links (
  slug text primary key check (slug ~ '^[a-z0-9-]{2,40}$'),
  nome text not null,
  destino text not null check (destino ~ '^https://'),
  ativo boolean not null default true,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);
alter table cofre60.qr_links enable row level security;

create table if not exists cofre60.qr_leituras (
  id bigint generated always as identity primary key,
  slug text not null references cofre60.qr_links(slug) on update cascade,
  em timestamptz not null default now()
);
create index if not exists qr_leituras_slug_em on cofre60.qr_leituras(slug, em);
alter table cofre60.qr_leituras enable row level security;

insert into cofre60.qr_links (slug, nome, destino)
values ('cofre60', 'QR principal do Cofre 60', 'https://wkelvin-cmd.github.io/cofre-60/')
on conflict (slug) do nothing;

-- Usada pela função de redirecionamento (só service_role). Registra a leitura e devolve o destino
-- com utm_source=qrcode&utm_campaign=<slug>, que o jogo salva na origem do cadastro.
create or replace function public.cofre60_qr_resolver(p_slug text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare v_dest text; v_sep text;
begin
  select destino into v_dest from cofre60.qr_links where slug = lower(coalesce(p_slug,'')) and ativo;
  if v_dest is null then
    select destino into v_dest from cofre60.qr_links where slug = 'cofre60';
    if v_dest is null then return null; end if;
  else
    insert into cofre60.qr_leituras (slug) values (lower(p_slug));
  end if;
  v_sep := case when position('?' in v_dest) > 0 then '&' else '?' end;
  return v_dest || v_sep || 'utm_source=qrcode&utm_medium=qrcode&utm_campaign=' || lower(coalesce(nullif(p_slug,''),'cofre60'));
end $$;

create or replace function public.cofre60_admin_qr_listar(p_senha text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare e text := cofre60._admin_check(p_senha);
begin
  if e is not null then return jsonb_build_object('erro', e); end if;
  return jsonb_build_object('links', coalesce((select jsonb_agg(jsonb_build_object(
      'slug', q.slug, 'nome', q.nome, 'destino', q.destino, 'ativo', q.ativo,
      'leituras', (select count(*) from cofre60.qr_leituras r where r.slug = q.slug),
      'leituras_7d', (select count(*) from cofre60.qr_leituras r where r.slug = q.slug and r.em > now() - interval '7 days'),
      'cadastros', (select count(*) from cofre60.leads l where l.origem->>'utm_campaign' = q.slug and l.origem->>'utm_source' = 'qrcode'))
    order by q.criado_em) from cofre60.qr_links q), '[]'::jsonb));
end $$;

create or replace function public.cofre60_admin_qr_salvar(p_senha text, p_slug text, p_destino text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare e text := cofre60._admin_check(p_senha); n int;
begin
  if e is not null then return jsonb_build_object('erro', e); end if;
  if coalesce(p_destino,'') !~ '^https://[^\s]+\.[^\s]+' then return jsonb_build_object('erro','destino_invalido'); end if;
  update cofre60.qr_links set destino = trim(p_destino), atualizado_em = now() where slug = p_slug;
  get diagnostics n = row_count;
  if n = 0 then return jsonb_build_object('erro','qr_inexistente'); end if;
  return jsonb_build_object('ok', true);
end $$;

revoke execute on function public.cofre60_qr_resolver(text), public.cofre60_admin_qr_listar(text),
  public.cofre60_admin_qr_salvar(text,text,text) from public, anon, authenticated;
grant execute on function public.cofre60_qr_resolver(text) to service_role;
grant execute on function public.cofre60_admin_qr_listar(text), public.cofre60_admin_qr_salvar(text,text,text) to anon;
