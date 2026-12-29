-- 陪伴小窝 Supabase schema（免费版可用）
-- 在 Supabase 控制台 SQL Editor 里整段执行。
-- 思路：匿名登录拿到 auth.uid()，members.auth_user_id 绑定身份；
-- 所有表开启 RLS，只有同一 couple 的成员能读写本小窝数据。
-- 位置是敏感数据：传输走 HTTPS，服务端最小化保留，建议定期清理旧轨迹。

create extension if not exists pgcrypto;

create table if not exists public.couples (
  id uuid primary key default gen_random_uuid(),
  invite_code text not null unique,
  anniversary_date date,
  created_at timestamptz not null default now()
);

create table if not exists public.members (
  id uuid primary key default gen_random_uuid(),
  couple_id uuid not null references public.couples(id) on delete cascade,
  auth_user_id uuid not null,
  nickname text not null,
  sharing_enabled boolean not null default true,
  battery_level int,
  is_charging boolean,
  network_type text,
  last_active_at timestamptz,
  last_latitude double precision,
  last_longitude double precision,
  last_location_at timestamptz,
  place_name text,
  last_opened_at timestamptz,
  created_at timestamptz not null default now(),
  unique (couple_id, auth_user_id)
);

create table if not exists public.location_points (
  id uuid primary key default gen_random_uuid(),
  couple_id uuid not null references public.couples(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  latitude double precision not null,
  longitude double precision not null,
  accuracy double precision,
  created_at timestamptz not null default now()
);
create index if not exists location_points_couple_time_idx
  on public.location_points (couple_id, created_at desc);

create table if not exists public.events (
  id uuid primary key default gen_random_uuid(),
  couple_id uuid not null references public.couples(id) on delete cascade,
  member_id uuid references public.members(id) on delete set null,
  type text not null, -- joined/app_open/report/arrived/left/sos/sharing_on/sharing_off
  title text not null,
  body text,
  created_at timestamptz not null default now()
);
create index if not exists events_couple_time_idx on public.events (couple_id, created_at desc);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  couple_id uuid not null references public.couples(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  body text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.places (
  id uuid primary key default gen_random_uuid(),
  couple_id uuid not null references public.couples(id) on delete cascade,
  name text not null, -- 家 / 公司 / 店里
  latitude double precision not null,
  longitude double precision not null,
  radius_meters int not null default 200,
  created_at timestamptz not null default now()
);

-- 是否为该 couple 成员。用 security definer 避免 RLS 递归。
create or replace function public.is_couple_member(target_couple_id uuid)
returns boolean
language sql
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.members
    where couple_id = target_couple_id and auth_user_id = auth.uid()
  );
$$;

alter table public.couples enable row level security;
alter table public.members enable row level security;
alter table public.location_points enable row level security;
alter table public.events enable row level security;
alter table public.messages enable row level security;
alter table public.places enable row level security;

-- couples：已登录用户可创建；成员可读自己小窝。
-- 注意：用暗号加入时需要先按 invite_code 查到 couple，骨架阶段允许已登录用户按暗号查询，
-- 正式上线建议改成 RPC 函数校验暗号并限流，避免枚举暗号。
create policy "couples_insert_authenticated" on public.couples
  for insert to authenticated with check (true);
create policy "couples_select_member_or_invite_lookup" on public.couples
  for select to authenticated using (true);

-- members：自己可加入；同小窝成员可互相查看状态；只能改自己那行。
create policy "members_insert_self" on public.members
  for insert to authenticated with check (auth_user_id = auth.uid());
create policy "members_select_couple" on public.members
  for select to authenticated using (public.is_couple_member(couple_id));
create policy "members_update_self" on public.members
  for update to authenticated
  using (auth_user_id = auth.uid())
  with check (auth_user_id = auth.uid());

-- 其余表：同小窝成员可读；写入必须带自己的 member_id（骨架阶段简化校验）。
create policy "location_points_select_couple" on public.location_points
  for select to authenticated using (public.is_couple_member(couple_id));
create policy "location_points_insert_couple" on public.location_points
  for insert to authenticated with check (public.is_couple_member(couple_id));

create policy "events_select_couple" on public.events
  for select to authenticated using (public.is_couple_member(couple_id));
create policy "events_insert_couple" on public.events
  for insert to authenticated with check (public.is_couple_member(couple_id));

create policy "messages_select_couple" on public.messages
  for select to authenticated using (public.is_couple_member(couple_id));
create policy "messages_insert_couple" on public.messages
  for insert to authenticated with check (public.is_couple_member(couple_id));

create policy "places_all_couple" on public.places
  for all to authenticated
  using (public.is_couple_member(couple_id))
  with check (public.is_couple_member(couple_id));

-- 上线前待办：
-- 1) 把 couples 的 select 策略收紧为 RPC 暗号校验 + 限流；
-- 2) 给 location_points 做保留期清理（如只保留 30 天）；
-- 3) 开启 Supabase Auth 匿名登录；
-- 4) 隐私政策里写清位置用途、保留期、删除方式。

-- 网站版补充（如果表已存在，上面 create 不会加新列，这里补齐）
alter table public.couples add column if not exists anniversary_date date;
alter table public.members add column if not exists place_name text;
alter table public.members add column if not exists last_opened_at timestamptz;

-- 开启实时同步：对方位置/动态/留言一变，页面立刻刷新（页面也有 15 秒轮询兜底）
alter publication supabase_realtime add table public.members;
alter publication supabase_realtime add table public.events;
alter publication supabase_realtime add table public.messages;
alter publication supabase_realtime add table public.location_points;
