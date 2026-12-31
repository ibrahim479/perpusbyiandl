-- PustakaKampus: jalankan seluruh SQL ini di Supabase > SQL Editor.
create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null default 'Mahasiswa',
  username text unique,
  email text,
  nim text,
  role text not null default 'mahasiswa' check (role in ('mahasiswa','petugas','kepala','admin')),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.books (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  title text not null,
  author text not null,
  publisher text,
  year integer,
  category text not null default 'Umum',
  description text,
  stock_total integer not null default 0 check (stock_total >= 0),
  stock_available integer not null default 0 check (stock_available >= 0 and stock_available <= stock_total),
  created_at timestamptz not null default now()
);

create table if not exists public.loans (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id),
  book_id uuid not null references public.books(id),
  requested_at timestamptz not null default now(),
  loan_date date,
  due_date date,
  returned_at date,
  status text not null default 'menunggu' check (status in ('menunggu','dipinjam','dikembalikan','ditolak')),
  processed_by uuid references public.profiles(id),
  note text
);
create index if not exists loans_user_id_idx on public.loans(user_id);
create index if not exists loans_book_id_idx on public.loans(book_id);

create or replace function public.handle_new_user() returns trigger language plpgsql security definer set search_path=public as $$
begin
  insert into public.profiles(id,name,username,email,nim,role)
  values(new.id, coalesce(new.raw_user_meta_data->>'name','Mahasiswa'), nullif(new.raw_user_meta_data->>'username',''), new.email, nullif(new.raw_user_meta_data->>'nim',''), 'mahasiswa')
  on conflict (id) do nothing;
  return new;
end; $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute procedure public.handle_new_user();

create or replace function public.current_role() returns text language sql stable security definer set search_path=public as $$
 select role from public.profiles where id=auth.uid() and active=true limit 1;
$$;

alter table public.profiles enable row level security;
alter table public.books enable row level security;
alter table public.loans enable row level security;

-- Profiles: pengguna melihat profil sendiri; petugas/admin mengelola anggota; kepala/admin melihat semua.
drop policy if exists "profiles_read" on public.profiles;
create policy "profiles_read" on public.profiles for select to authenticated using (id=auth.uid() or public.current_role() in ('petugas','kepala','admin'));
drop policy if exists "profiles_staff_update" on public.profiles;
create policy "profiles_staff_update" on public.profiles for update to authenticated using (public.current_role() = 'admin') with check (public.current_role() = 'admin');

-- Buku: katalog dapat dibaca publik; hanya petugas/admin yang mengubah.
drop policy if exists "books_public_read" on public.books;
create policy "books_public_read" on public.books for select using (true);
drop policy if exists "books_staff_insert" on public.books;
create policy "books_staff_insert" on public.books for insert to authenticated with check (public.current_role() in ('petugas','admin'));
drop policy if exists "books_staff_update" on public.books;
create policy "books_staff_update" on public.books for update to authenticated using (public.current_role() in ('petugas','admin')) with check (public.current_role() in ('petugas','admin'));
drop policy if exists "books_staff_delete" on public.books;
create policy "books_staff_delete" on public.books for delete to authenticated using (public.current_role() in ('petugas','admin'));

-- Transaksi hanya dapat dibaca mahasiswa pemiliknya dan petugas/kepala/admin.
drop policy if exists "loans_read" on public.loans;
create policy "loans_read" on public.loans for select to authenticated using (user_id=auth.uid() or public.current_role() in ('petugas','kepala','admin'));

-- Semua perubahan status transaksi melalui RPC agar stok diperbarui atomik.
create or replace function public.request_loan(p_book_id uuid) returns uuid language plpgsql security definer set search_path=public as $$
declare v_id uuid; v_stock int;
begin
 if auth.uid() is null or public.current_role() <> 'mahasiswa' then raise exception 'Hanya mahasiswa yang dapat mengajukan peminjaman.'; end if;
 select stock_available into v_stock from public.books where id=p_book_id for update;
 if not found then raise exception 'Buku tidak ditemukan.'; end if;
 if v_stock < 1 then raise exception 'Stok buku sedang habis.'; end if;
 if exists(select 1 from public.loans where user_id=auth.uid() and book_id=p_book_id and status in ('menunggu','dipinjam')) then raise exception 'Kamu masih memiliki pengajuan/peminjaman aktif untuk buku ini.'; end if;
 insert into public.loans(user_id,book_id,status) values(auth.uid(),p_book_id,'menunggu') returning id into v_id;
 return v_id;
end; $$;

create or replace function public.process_loan(p_loan_id uuid,p_decision text) returns void language plpgsql security definer set search_path=public as $$
declare v_book uuid; v_status text; v_stock int;
begin
 if auth.uid() is null or public.current_role() not in ('petugas','admin') then raise exception 'Akses petugas diperlukan.'; end if;
 if p_decision not in ('approve','reject') then raise exception 'Keputusan tidak valid.'; end if;
 select book_id,status into v_book,v_status from public.loans where id=p_loan_id for update;
 if not found or v_status <> 'menunggu' then raise exception 'Pengajuan tidak ditemukan atau sudah diproses.'; end if;
 if p_decision='reject' then update public.loans set status='ditolak',processed_by=auth.uid() where id=p_loan_id;
 else
  select stock_available into v_stock from public.books where id=v_book for update;
  if v_stock < 1 then raise exception 'Stok buku habis.'; end if;
  update public.books set stock_available=stock_available-1 where id=v_book;
  update public.loans set status='dipinjam',loan_date=current_date,due_date=current_date+7,processed_by=auth.uid() where id=p_loan_id;
 end if;
end; $$;

create or replace function public.return_loan(p_loan_id uuid) returns void language plpgsql security definer set search_path=public as $$
declare v_book uuid; v_status text;
begin
 if auth.uid() is null or public.current_role() not in ('petugas','admin') then raise exception 'Akses petugas diperlukan.'; end if;
 select book_id,status into v_book,v_status from public.loans where id=p_loan_id for update;
 if not found or v_status <> 'dipinjam' then raise exception 'Transaksi tidak berstatus dipinjam.'; end if;
 update public.loans set status='dikembalikan',returned_at=current_date,processed_by=auth.uid() where id=p_loan_id;
 update public.books set stock_available=least(stock_total,stock_available+1) where id=v_book;
end; $$;

revoke all on function public.request_loan(uuid) from public;
revoke all on function public.process_loan(uuid,text) from public;
revoke all on function public.return_loan(uuid) from public;
grant execute on function public.request_loan(uuid) to authenticated;
grant execute on function public.process_loan(uuid,text) to authenticated;
grant execute on function public.return_loan(uuid) to authenticated;

-- Hak akses dasar; RLS di atas tetap membatasi baris yang dapat diakses.
grant usage on schema public to anon, authenticated;
grant select on public.books to anon, authenticated;
grant insert, update, delete on public.books to authenticated;
grant select on public.profiles to authenticated;
grant update on public.profiles to authenticated;
grant select on public.loans to authenticated;

-- Contoh buku awal (boleh dijalankan sekali; kode harus unik).
insert into public.books(code,title,author,publisher,year,category,description,stock_total,stock_available) values
('BK001','Algoritma dan Pemrograman','Rinaldi Munir','Informatika',2021,'Teknologi','Dasar algoritma dan pemrograman.',5,5),
('BK002','Basis Data','Abdul Kadir','Andi',2020,'Teknologi','Konsep dan penerapan basis data.',4,4),
('BK003','Pengantar Sistem Informasi','Tata Sutabri','Andi',2019,'Sistem Informasi','Dasar sistem informasi.',3,3)
on conflict (code) do nothing;
