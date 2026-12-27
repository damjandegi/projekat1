# Podešavanje slanja POS arhiva na zajednički mejl

Arhive se šalju isključivo na **damjandegi1@gmail.com**. PDF ostaje u privatnom Supabase Storage bucket-u i kada slanje mejla nije dostupno.

## Jednokratno podešavanje

1. Napraviti nalog na Resend-u.
2. Verifikovati adresu pošiljaoca ili domen u Resend-u. Za produkciju je preporučen sopstveni domen.
3. U Resend-u napraviti API ključ sa dozvolom za slanje mejlova.
4. U Supabase Dashboard-u otvoriti **Project → Edge Functions → Secrets**.
5. Dodati sledeće secrets:
   - `RESEND_API_KEY` — API ključ iz Resend-a.
   - `RESEND_FROM_EMAIL` — verifikovana adresa pošiljaoca, npr. `POS arhiva <arhiva@vas-domen.rs>`.
6. Sačuvati secrets i u POS administraciji napraviti probnu arhivu. U tabeli arhiva status treba da bude **POSLAT**.

Ne stavljati API ključ u `admin.html`, GitHub ili javni kod i ne slati ga kroz čet.

## Ponašanje sistema

- Ručno sačuvane PDF arhive pokušavaju da se pošalju odmah.
- Polugodišnja arhiva se pravi automatski 1. januara i 1. jula u 01:00 UTC.
- Ako mejl servis nije podešen ili odbije poruku, PDF ostaje sačuvan, a status i greška se prikazuju u arhivi.
- Neuspešno slanje može da se ponovi iz administracije.
- Kod automatske polugodišnje arhive, čišćenje završenih porudžbina se završava kada se vlasnik ili administrator sledeći put prijavi; do tada originalni podaci ostaju u bazi.
