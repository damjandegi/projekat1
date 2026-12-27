# Rezervna kopija Supabase projekta (Free plan)

Projekat je trenutno na Supabase Free planu. Na tom planu nema automatskih dnevnih kopija baze koje su dostupne na Pro/Team/Enterprise planovima, a PITR je plaćeni dodatak za Pro i više planove.

## Ručna kopija baze

1. Instalirati Supabase CLI i Docker Desktop.
2. U Supabase Dashboard-u otvoriti **Connect** i kopirati database connection string. Koristiti session pooler ako direktna veza nije dostupna.
3. Pokrenuti sledeće komande lokalno, u privatnom folderu za backup:

```bash
supabase db dump --remote="[CONNECTION_STRING]" -f roles.sql --role-only
supabase db dump --remote="[CONNECTION_STRING]" -f schema.sql
supabase db dump --remote="[CONNECTION_STRING]" -f data.sql --use-copy --data-only
```

**Važno:** connection string sadrži lozinku baze. Ne stavljati ga u GitHub, ne slati u chat i ne čuvati u javnom folderu.

Datoteka `data.sql` može sadržati podatke korisnika, hash-eve lozinki, MFA tajne i aktivne sesije. Backup čuvati šifrovano i ograničiti pristup.

## Storage fajlovi

SQL dump ne sadrži same fajlove iz Storage-a. Privatni bucket `pos-archives` i PDF arhive moraju se kopirati odvojeno (preuzeti sve objekte iz bucketa i čuvati ih zajedno sa bazom). Samo kopiranje tabele `storage.objects` nije dovoljno.

## Šta je već sačuvano u GitHub-u

- SQL migracije za bazu.
- `send-archive-email` Edge Function.
- `automatic-semiannual-archive` Edge Function.
- Frontend POS aplikacija.

Vault tajne, Resend API ključ, cron token i podešavanja projekta ne smeju se upisivati u repozitorijum. Zabeležiti nazive tajni i ponovo ih podesiti bezbedno prilikom oporavka.

## Provera

Posle svake kopije proveriti da postoje sva tri SQL fajla i da PDF objekti iz `pos-archives` imaju zasebnu kopiju. Povremeno testirati vraćanje u odvojeni projekat, nikada prvo nad produkcionom bazom.
