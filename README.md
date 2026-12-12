# Što veliš? — v0.1.0
**Niko nije samo publika.** Interaktivni kvizovi i ankete za seminare, na crnogorskom jeziku.

## 1. Brza proba (bez naloga)
1. Raspakuj ZIP. Otvori `index.html` u Chrome/Edge ili pokreni lokalni web server iz tog foldera (`python -m http.server 8000`, pa otvori `http://localhost:8000`). Lokalni web server je pouzdaniji jer pregledači različito tretiraju localStorage za `file://` stranice.
2. Izaberi **Voditeljski prostor → Učitaj primjer → Pokreni sesiju**.
3. Otvori **Otvori projektor** i **Otvori kao učesnik** u zasebnim karticama istog pregledača. U demo režimu nema sinhronizacije između različitih uređaja. Za dodatne probne učesnike otvori nove kartice (ne privatni prozor).
4. Pokreni prvo pitanje, glasaj, zatvori glasanje, prikaži rezultate. Ponovi do kraja i izvezi CSV.

## 2. Supabase (online režim)
1. Kreiraj namjenski projekat na https://supabase.com/dashboard. Ne koristi postojeću bazu sa povjerljivim podacima. Izaberi EU region ako je dostupan.
2. U SQL Editor zalijepi kompletan sadržaj `supabase.sql` i pokreni ga. Ako postoji greška, ne objavljuj aplikaciju dok se ne otkloni.
3. U Authentication → Users kreiraj voditeljski nalog sa potvrđenim e-mailom i jakom lozinkom. U Auth konfiguraciji isključi javne registracije i anonimne Auth naloge. Učesnici ne koriste Auth; njima služi slučajno generisani pseudonim i lokalni ključ. Ne stavljaj lozinku u kod.
4. U postavkama projekta kopiraj Project URL i **publishable key** (ili legacy anon key) u `config.js`:
   ```js
   window.STO_CONFIG = { url: 'https://PROJECT.supabase.co', key: 'sb_publishable_...' };
   ```
   **Nikada nemoj koristiti secret key, service_role key niti lozinku baze.** Publishable ključ je namjerno javan; RPC funkcije i privatna šema ograničavaju pristup.
5. Kreiraj sesiju nakon prijave i isprobaj glasanje sa dva različita telefona. Provjeri da voditelj može upravljati samo svojim sesijama i da se tačan odgovor ne vidi prije objave. Za test opterećenja provjeri broj učesnika i odziv. Ne koristi demo režim na seminaru sa različitim uređajima.

## 3. GitHub Pages
1. Kreiraj javni repozitorijum `sto-velis` na svom GitHub nalogu.
2. U repozitorijum učitaj **sadržaj** ovog ZIP-a, ne sam ZIP. `index.html` mora biti u root-u.
3. Settings → Pages → Build and deployment → Deploy from a branch → `main` / `(root)` → Save.
4. GitHub će prikazati URL, tipično `https://KORISNIK.github.io/sto-velis/`. Otvori ga, prijavi se i ponovi test sa dva telefona. QR kod koristi trenutni URL.

## Funkcionalnosti
- Do 100 pitanja u sesiji; 2–8 opcija po pitanju; kviz (jedan tačan odgovor) i anketa (jedan izbor).
- Uređivač, lokalno automatsko čuvanje priprema, redosljed pitanja, više sesija i ponovno pokretanje pripreme sa novim kodom.
- Odvojeni prikazi voditelja, projektora i učesnika; QR, kod sesije, tačan odgovor i rezultati na zahtjev; tajmer do 120 sekundi.
- Rang-lista sa pseudonimima (opcionalna, jedan poen po tačnom odgovoru); jednak broj poena = isti rang. CSV agregiranih rezultata svih pitanja.
- Online: provjera vlasništva sesije, server-side rok za glasanje, jedan glas po pseudonimu i pitanju, privatna šema i ograničene RPC funkcije. Osvježavanje statusa na približno 2 sekunde, bez WebSocket zavisnosti.

## Ograničenja prve verzije
- Nije objavljeno na GitHub-u niti povezano sa stvarnim Supabase projektom. SQL i online ponašanje nijesu izvršeni u stvarnoj bazi. Lokalna poslovna logika je testirana u Node-u; browser end-to-end test nije bio moguć zbog pravila okruženja.
- Online režim ima sigurnosni limit 150 učesnika po sesiji; kapacitet nije potvrđen load testom. Za početak koristiti manju grupu. Provjeriti kvote i aktivnost besplatnog Supabase projekta prije seminara.
- Učesnici nemaju identifikaciju: isti pregledač ima jedan ključ po sesiji, ali brisanje podataka ili drugi uređaj omogućava dodatno glasanje. Ovo je alat za obuku, ne za formalna ili visokorizična glasanja. Nema zaštite od namjernog zagušenja javnih RPC funkcija.
- Pripreme i popis pokrenutih sesija se čuvaju u pregledaču voditelja; rezultati online sesije u bazi. Nema cloud biblioteke priprema, sinhronizacije voditeljskih uređaja, automatskog brisanja podataka ili samostalne administracije baze. Za brisanje po završetku, vlasnik Supabase projekta može koristiti SQL Editor: `delete from sv_private.rooms where code = 'KODSESIJE';` (briše i pripadajuće glasove). Ne koristiti za osjetljive lične podatke.
- Word cloud, višestruki izbor, rangiranje opcija, otvoreni odgovori, napredne teme i import pitanja planirani su za kasnije.
- Demo pitanja nijesu sadržaj stvarnog seminara; zamijeni ih svojim pitanjima.

## Tehničke napomene
Nema build koraka ili spoljašnjih biblioteka koje se učitavaju preko CDN-a. `qr.js` sadrži lokalno upakovan QRCode for JavaScript (Kazuhiko Arase, MIT). Vidi `THIRD-PARTY-NOTICES.txt`. Za provjeru lokalne logike pokreni `node tests/demo.cjs` iz root-a repozitorijuma.
