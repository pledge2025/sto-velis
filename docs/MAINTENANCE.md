# Održavanje repozitorijuma

- `main` je radna aplikacija na GitHub Pages. `develop` ili posebna grana `studio` za razvoj, uz zaseban testni Supabase projekat. Grana sama po sebi ne izoluje bazu. Studio kandidat ne prepisivati preko `main`.
- Prije većih izmjena napravi tag ili GitHub Release. U release ne stavljaj konfiguracije sa privatnim podacima niti stvarne rezultate.
- Jedan pregledan commit po funkcionalnoj cjelini. Ažuriraj CHANGELOG, ROADMAP i testove.
- Runtime datoteke ostaju u root-u radi postojećih putanja, QR i PWA kompatibilnosti. Dokumentacija je u `docs/`, SQL u `migrations/`, testovi u `tests/`.
- `docs/archive/` i `tests/archive/` su istorijski materijal; ne tretirati ih kao važeće uputstvo ili aktivne testove.
- Prije objave: lokalni testovi, provjera na testnoj bazi za SQL promjene, fizički telefon i projektor, zatim objava. Ne mijenjaj produkciju tokom radionice.
