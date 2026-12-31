-- Jalankan setelah dua akun demo dibuat melalui Supabase Dashboard > Authentication > Users.
-- Buat akun berikut dengan password: PustakaDemo!2026
-- Centang/aktifkan Email confirmed saat membuat akun agar bisa langsung login.
-- Email demo mahasiswa: mahasiswa.demo@pustakakampus.test
-- Email demo petugas:   petugas.demo@pustakakampus.test
-- Setelah akun muncul pada tabel auth.users, jalankan SQL ini.

update public.profiles
set name = 'Demo Mahasiswa', nim = 'DEMO001', role = 'mahasiswa', active = true
where email = 'mahasiswa.demo@pustakakampus.test';

update public.profiles
set name = 'Demo Petugas', nim = null, role = 'petugas', active = true
where email = 'petugas.demo@pustakakampus.test';

-- Verifikasi hasil. Kedua baris harus muncul dan memiliki role sesuai.
select name, email, role, active
from public.profiles
where email in ('mahasiswa.demo@pustakakampus.test','petugas.demo@pustakakampus.test');
