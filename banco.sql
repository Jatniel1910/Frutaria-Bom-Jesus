-- BOM FRUTARIA: cole tudo no SQL Editor do Supabase e execute uma vez.
-- Pode ser executado de novo em atualizações: não apaga os dados.
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists privado;

-- Os dados ficam fechados. O app só chega neles pelas funções abaixo.
create table if not exists privado.docs(
  colecao text not null, id text not null, dados jsonb not null default '{}'::jsonb,
  atualizado timestamptz not null default now(), primary key(colecao,id));
alter table privado.docs enable row level security;
revoke all on schema privado from public, anon, authenticated;
revoke all on all tables in schema privado from public, anon, authenticated;

-- Avisa os outros celulares que algo mudou, sem mostrar o conteúdo.
create table if not exists public.pulso(colecao text primary key, vez bigint not null default 0);
alter table public.pulso enable row level security;
revoke all on public.pulso from anon, authenticated;
grant select on public.pulso to authenticated;
drop policy if exists pulso_ler on public.pulso;
create policy pulso_ler on public.pulso for select to authenticated using (true);
do $$ begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
     and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='pulso')
  then alter publication supabase_realtime add table public.pulso; end if;
end $$;

create or replace function privado.eu() returns text language sql stable set search_path='' as $$ select auth.uid()::text $$;
create or replace function privado.adm(u text) returns boolean language sql stable set search_path='' as $$
  select coalesce((select dados->>'admin'='true' or dados->>'dono'='true' from privado.docs where colecao='usuarios' and id=u),false) $$;
create or replace function privado.dono(u text) returns boolean language sql stable set search_path='' as $$
  select coalesce((select dados->>'dono'='true' from privado.docs where colecao='usuarios' and id=u),false) $$;
create or replace function privado.papel(u text, f text) returns text language sql stable set search_path='' as $$
  select coalesce((select dados->'f'->>f from privado.docs where colecao='acessos' and id=u),'') $$;
create or replace function privado.algum(u text) returns boolean language sql stable set search_path='' as $$
  select privado.adm(u) or exists(select 1 from unnest(array['f1','f2','f3','f4','f5']) f where privado.papel(u,f)<>'') $$;

-- junta dois registros, campo por campo
create or replace function privado.junta(a jsonb, b jsonb) returns jsonb language plpgsql immutable set search_path='' as $$
declare k text; v jsonb; r jsonb := coalesce(a,'{}'::jsonb);
begin
  for k,v in select * from jsonb_each(b) loop
    if jsonb_typeof(v)='object' and jsonb_typeof(r->k)='object' then r := jsonb_set(r,array[k],privado.junta(r->k,v));
    else r := r || jsonb_build_object(k,v); end if;
  end loop; return r;
end $$;

-- separa "filiais/f2/dias" em filial e tipo
create or replace function privado.parte(c text, out f text, out t text) language plpgsql immutable set search_path='' as $$
declare m text[];
begin
  if c in ('itens','dias','lanc','despesas','frango') then f:='f1'; t:=c; return; end if;
  if c in ('empresas','acessos','usuarios') then f:=''; t:=c; return; end if;
  m := regexp_match(c,'^filiais/(f[2-5])/(itens|dias|lanc|despesas|frango)$');
  if m is null then raise exception 'caminho invalido'; end if;
  f:=m[1]; t:=m[2];
end $$;

-- valor salvo por alguém fica travado; o sugerido pelo sistema (vs) ainda não
create or replace function privado.travado(m jsonb) returns boolean language sql immutable set search_path='' as $$
  select coalesce(m->>'t' in ('c','p') and jsonb_typeof(m->'v')='number' and coalesce(m->>'vs','')<>'true',false) $$;

create or replace function public.ler(c text) returns table(id text, dados jsonb) language plpgsql stable security definer set search_path='' as $$
declare u text := privado.eu(); p record; a boolean; pp text;
begin
  if u is null then raise exception 'sem login'; end if;
  select * into p from privado.parte(c); a := privado.adm(u);
  if a then return query select d.id,d.dados from privado.docs d where d.colecao=c; return; end if;
  if p.t in ('lanc','acessos') then return query select d.id,d.dados from privado.docs d where d.colecao=c and d.id=u; return; end if;
  if p.t='usuarios' then return query select d.id,d.dados from privado.docs d where d.colecao=c and (d.id=u or privado.algum(u)); return; end if;
  if p.t='empresas' then return query select d.id,d.dados from privado.docs d where d.colecao=c and privado.papel(u,d.id)<>''; return; end if;
  if p.t='despesas' then return; end if;
  pp := privado.papel(u,p.f); if pp='' then return; end if;
  if p.t='frango' and pp<>'resp' then return; end if; -- frango: só administrador e responsável da empresa
  if p.t='dias' and pp in ('vendas','estoque','compras','ambos') then -- só o estoque, que põe o valor, recebe os preços das compras
    return query select d.id, jsonb_build_object('m',coalesce((select jsonb_object_agg(e.key,
      case when pp='estoque' and e.value->>'t' in ('c','p') then e.value
           else (e.value-'v'-'vs'-'vq'-'hv'-'pk') || case when privado.travado(e.value) then '{"vt":true}'::jsonb else '{}'::jsonb end end) from jsonb_each(d.dados->'m') e),'{}'::jsonb)) from privado.docs d where d.colecao=c; return;
  end if;
  return query select d.id,d.dados from privado.docs d where d.colecao=c;
end $$;

create or replace function privado.ultimo_preco(c text, item text, medida text) returns jsonb language sql stable set search_path='' as $$
  select coalesce((select e.value->'v' from privado.docs q, jsonb_each(q.dados->'m') e
    where q.colecao=c and e.value->>'t'='c' and e.value->>'i'=item and e.value->>'u'=medida
      and coalesce(e.value->>'x','')<>'true' and jsonb_typeof(e.value->'v')='number'
    order by q.id desc, e.value->>'h' desc limit 1),'null'::jsonb) $$;

create or replace function public.gravar(c text, i text, modo text, d jsonb) returns void language plpgsql security definer set search_path='' as $$
declare u text := privado.eu(); p record; a boolean; pp text; velho jsonb; novo jsonb; hoje text := to_char(now() at time zone 'America/Fortaleza','YYYY-MM-DD'); k text; x jsonb; o jsonb; avulso boolean; res jsonb; corte text := to_char((now() - interval '10 minutes') at time zone 'America/Fortaleza','YYYY-MM-DD');
begin
  if u is null then raise exception 'sem login'; end if;
  if i !~ '^[A-Za-z0-9_-]{1,120}$' then raise exception 'caminho invalido'; end if;
  if modo not in ('set','update','delete') or (modo<>'delete' and jsonb_typeof(d) is distinct from 'object') then raise exception 'pedido invalido'; end if;
  select * into p from privado.parte(c); a := privado.adm(u); pp := case when p.f<>'' then privado.papel(u,p.f) else '' end;
  perform pg_advisory_xact_lock(hashtext(c||'/'||i));
  select dados into velho from privado.docs where colecao=c and id=i;
  if p.t='usuarios' then raise exception 'sem permissao';
  elsif p.t='lanc' then -- venda: só a própria pessoa, nem o administrador muda a de outra
    if i<>u or not (a or (pp in ('vendas','ambos') and exists(select 1 from privado.docs q where q.colecao='acessos' and q.id=u and q.dados->'l'->>p.f='true'))) then raise exception 'sem permissao'; end if;
    if modo='delete' then raise exception 'sem permissao'; end if;
  elsif p.t='frango' then -- recebido (rv, rk em kg) e devolvido (dv, dk em kg)
    if not (a or pp='resp') then raise exception 'sem permissao'; end if;
    if i !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or modo='update' then raise exception 'pedido invalido'; end if;
    if modo='set' then
      if exists(select 1 from jsonb_each(d) q where q.key not in ('rv','rk','dv','dk','w','h') or (q.key in ('rv','rk','dv','dk') and jsonb_typeof(q.value) not in ('number','null'))) then raise exception 'pedido invalido'; end if;
      if coalesce((d->>'rv')::numeric,0)<=0 or coalesce((d->>'rk')::numeric,0)<0 or coalesce((d->>'dv')::numeric,0)<0 or coalesce((d->>'dk')::numeric,0)<0
        or coalesce((d->>'dv')::numeric,0)>(d->>'rv')::numeric or coalesce((d->>'dk')::numeric,0)>coalesce((d->>'rk')::numeric,0) then raise exception 'valor invalido'; end if;
      d := d || jsonb_build_object('w',u,'h',to_char(now() at time zone 'America/Fortaleza','HH24:MI:SS'));
    end if;
  elsif p.t='acessos' then
    if not a or i=u or privado.dono(i) then raise exception 'sem permissao'; end if;
    if privado.adm(i) and not privado.dono(u) then raise exception 'sem permissao'; end if;
  elsif p.t='dias' and modo<>'delete' then
    if not a and (pp not in ('compras','vendas','ambos','resp','estoque') or exists(select 1 from jsonb_object_keys(d) q where q<>'m')) then raise exception 'sem permissao'; end if;
    if d ? 'm' and jsonb_typeof(d->'m') is distinct from 'object' then raise exception 'sem permissao'; end if;
    for k,x in select * from jsonb_each(coalesce(d->'m','{}'::jsonb)) loop
      o := velho->'m'->k;
      if jsonb_typeof(x)<>'object' then raise exception 'sem permissao'; end if;
      x := x - 'vs' - 'vq' - 'vt' - 'hv';
      -- dia encerrado: o que já foi conferido num dia anterior só muda com o administrador master
      -- (quem põe valor ainda pode informar o que ficou sem valor)
      if not privado.dono(u) then
        res := coalesce(o,'{}'::jsonb) || x;
        if o->>'t' in ('c','p') and (o->>'t'='c' or o->>'st'='nao') and coalesce(nullif(o->>'g',''),i)<corte then
          if exists(select 1 from jsonb_object_keys(x) q where q not in ('v','pk')) then raise exception 'dia encerrado'; end if;
        elsif (res->>'t'='c' or (res->>'t'='p' and res->>'st'='nao')) and coalesce(nullif(res->>'g',''),i)<corte then raise exception 'dia encerrado';
        end if;
      end if;
      -- mercadoria avulsa só entra na compra quando o administrador master aceita (ap)
      if not privado.dono(u) then
        if x ? 'ap' or (x ? 'av' and x->'av' is distinct from o->'av' and not (not a and pp='estoque' and o is null)) then raise exception 'sem permissao'; end if;
        if o->>'av'='true' and o->>'t'='p' and coalesce(o->>'ap','')<>'sim' and exists(select 1 from jsonb_object_keys(x) q where q not in ('v','pk','x')) then raise exception 'sem permissao'; end if;
      elsif x ? 'ap' and (o->>'av' is distinct from 'true' or coalesce(x->>'ap','') not in ('','sim','nao')) then raise exception 'pedido invalido';
      end if;
      -- pk: peso médio de cada unidade, nos itens comprados por quilo
      if x ? 'pk' then
        if jsonb_typeof(x->'pk') not in ('number','null') or (jsonb_typeof(x->'pk')='number' and (x->>'pk')::numeric<=0) then raise exception 'sem permissao'; end if;
        if privado.travado(o) and coalesce(x->'pk','null') is distinct from coalesce(o->'pk','null') and not privado.dono(u) and pp not in ('compras','ambos') then raise exception 'valor travado'; end if;
      end if;
      -- mercadoria avulsa: quem recebe o pedido inclui o que mandou a mais, num dia que já tem pedido
      avulso := not a and pp='estoque' and o is null and x->>'t'='p';
      if avulso then
        if velho is null or not exists(select 1 from jsonb_each(velho->'m') e where e.value->>'t' in ('c','p') and coalesce(e.value->>'x','')<>'true')
          or exists(select 1 from jsonb_object_keys(x) q where q not in ('t','i','q','u','n','b','h','w','st','gr','av','nm'))
          or x->'av' is distinct from 'true'::jsonb or jsonb_typeof(x->'q') is distinct from 'number' or jsonb_typeof(x->'i') is distinct from 'string' or coalesce(x->>'st','')<>''
          or coalesce(x->>'u','') not in ('cx','sc','sa','fd','un') or length(x->>'i')>120 or length(coalesce(x->>'nm',''))>60 or length(coalesce(x->>'gr',''))>160
          or coalesce(jsonb_typeof(x->'n'),'null') not in ('number','null') then raise exception 'sem permissao'; end if;
        if (x->>'q')::numeric<=0 then raise exception 'sem permissao'; end if;
        x := x || jsonb_build_object('w',u,'h',to_char(now() at time zone 'America/Fortaleza','HH24:MI:SS'));
      elsif not a and pp='estoque' and x='{"x":true}'::jsonb and o->>'t'='p' and o->>'av'='true' and o->>'w'=u and not privado.travado(o) then
        null; -- desiste da avulsa que ele mesmo incluiu, antes de salvar o valor
      elsif not a then
        if pp in ('resp','estoque') and (o is null or o->>'t' not in ('c','p') or coalesce(o->>'x','')='true' or exists(select 1 from jsonb_object_keys(x) q where q not in ('v','pk')) or jsonb_typeof(x->'v') is distinct from 'number') then raise exception 'sem permissao'; end if;
        if pp='vendas' and (coalesce(o->>'t','s')<>'s' or coalesce(x->>'t',o->>'t','')<>'s') then raise exception 'sem permissao'; end if;
        if pp='compras' then
          if coalesce(x->>'t',o->>'t','')='s' then -- baixa do estoque: cada comprador só mexe na sua
            if o is not null and (o->>'t' is distinct from 's' or o->>'w' is distinct from u) then raise exception 'sem permissao'; end if;
            x := x || jsonb_build_object('w',u);
          elsif coalesce(o->>'t','c') not in ('c','p') or coalesce(x->>'t',o->>'t','') not in ('c','p') then raise exception 'sem permissao'; end if;
        end if;
        if pp='ambos' and (coalesce(o->>'t','s') not in ('s','c','p') or coalesce(x->>'t',o->>'t','') not in ('s','c','p')) then raise exception 'sem permissao'; end if;
      end if;
      if not a and (pp in ('compras','ambos') or avulso) then
        -- quem compra não define preço: o item novo recebe, como sugestão, o último valor pago na mesma medida
        x := x - 'v' - 'pk';
        if coalesce(x->>'t',o->>'t','') in ('c','p') and (o is null or (x ? 'u' and x->>'u' is distinct from o->>'u')) then
          if privado.travado(o) then raise exception 'valor travado'; end if;
          x := x || jsonb_build_object('v',privado.ultimo_preco(c,coalesce(x->>'i',o->>'i'),x->>'u'),'vs',true);
        end if;
      elsif x ? 'v' and coalesce(x->>'t',o->>'t','') in ('c','p') then
        -- depois de salvo, só o administrador master muda o valor
        if privado.travado(o) and x->'v' is distinct from o->'v' and not privado.dono(u) then raise exception 'valor travado'; end if;
        if jsonb_typeof(x->'v')='number' and (x->>'v')::numeric<0 then raise exception 'sem permissao'; end if;
        if o is null then x := x || jsonb_build_object('vs',false,'vq',u);
        elsif not privado.travado(o) or x->'v' is distinct from o->'v' then
          -- cada mudança entra no histórico, que não pode ser apagado
          x := x || jsonb_build_object('vs',false,'vq',u,'hv',
            (case when jsonb_typeof(o->'hv')='array' then o->'hv' when privado.travado(o) then jsonb_build_array(jsonb_build_object('d',i,'h',coalesce(o->>'h',''),'v',o->'v')) else '[]'::jsonb end)
            || jsonb_build_array(jsonb_build_object('d',hoje,'h',to_char(now() at time zone 'America/Fortaleza','HH24:MI'),'v',x->'v','w',u) || case when jsonb_typeof(x->'pk')='number' then jsonb_build_object('pk',x->'pk') else '{}'::jsonb end));
        end if;
      end if;
      d := jsonb_set(d,array['m',k],x);
    end loop;
    if not a and not (d ? 'm') then raise exception 'sem permissao'; end if;
  elsif p.t='dias' then if not privado.dono(u) then raise exception 'sem permissao'; end if;
  elsif not a then raise exception 'sem permissao'; end if;
  if modo='delete' then delete from privado.docs where colecao=c and id=i;
  else
    if modo='update' and velho is null then raise exception 'nao existe'; end if;
    novo := case when modo='update' or p.t in ('dias','lanc') then privado.junta(velho,d) else d end;
    if pg_column_size(novo)>400000 then raise exception 'registro muito grande'; end if;
    insert into privado.docs(colecao,id,dados) values(c,i,novo) on conflict(colecao,id) do update set dados=excluded.dados, atualizado=now();
  end if;
  insert into public.pulso values(c,1) on conflict(colecao) do update set vez=public.pulso.vez+1;
end $$;

-- só o dono escolhe outros administradores
create or replace function public.definir_admin(alvo text, sim boolean) returns void language plpgsql security definer set search_path='' as $$
begin
  if privado.eu() is null or not privado.dono(privado.eu()) or privado.dono(alvo) then raise exception 'sem permissao'; end if;
  update privado.docs set dados=dados||jsonb_build_object('admin',sim) where colecao='usuarios' and id=alvo;
  insert into public.pulso values('usuarios',1) on conflict(colecao) do update set vez=public.pulso.vez+1;
end $$;

-- o dono pode criar uma senha nova para quem esqueceu
create or replace function public.nova_senha(alvo text, senha text) returns void language plpgsql security definer set search_path='' as $$
begin
  if privado.eu() is null or not privado.dono(privado.eu()) or privado.dono(alvo) then raise exception 'sem permissao'; end if;
  if length(senha)<8 then raise exception 'senha curta'; end if;
  update auth.users set encrypted_password=extensions.crypt(senha,extensions.gen_salt('bf',10)), updated_at=now() where id=alvo::uuid;
end $$;

-- a primeira conta criada vira a dona; as outras entram sem acesso nenhum
create or replace function privado.nova_conta() returns trigger language plpgsql security definer set search_path='' as $$
declare primeira boolean;
begin
  perform pg_advisory_xact_lock(77);
  primeira := not exists(select 1 from privado.docs where colecao='usuarios');
  insert into privado.docs(colecao,id,dados) values('usuarios',new.id::text,jsonb_build_object('nome',left(coalesce(nullif(trim(new.raw_user_meta_data->>'nome'),''),'Pessoa sem nome'),60),'dono',primeira,'admin',primeira)) on conflict do nothing;
  insert into public.pulso values('usuarios',1) on conflict(colecao) do update set vez=public.pulso.vez+1;
  return new;
end $$;
drop trigger if exists frutaria_nova_conta on auth.users;
create trigger frutaria_nova_conta after insert on auth.users for each row execute function privado.nova_conta();

revoke all on all functions in schema privado from public, anon, authenticated;
revoke all on function public.ler(text), public.gravar(text,text,text,jsonb), public.definir_admin(text,boolean), public.nova_senha(text,text) from public, anon;
grant execute on function public.ler(text), public.gravar(text,text,text,jsonb), public.definir_admin(text,boolean), public.nova_senha(text,text) to authenticated;
