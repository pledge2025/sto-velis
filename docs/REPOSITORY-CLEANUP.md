# Jednokratno spremanje GitHub repozitorijuma

Osnova: dostavljeni `sto-velis-main.zip` (commit `2f40f8e2a54c4481159242dca5bc905d0977f87b`). Aplikacija ostaje v0.5.5.

## Postavljanje preko GitHub web interfejsa

1. Provjeri da je `main` još na istom commitu ili da u međuvremenu nije bilo novih funkcionalnih izmjena. Sačuvaj originalni ZIP i prethodni commit; opciono kreiraj tag/release `v0.5.5` ako već ne postoji.
2. Raspakuj novi ZIP. Na GitHub-u, u root-u grane `main`, izaberi Add file → Upload files. Prevuci direktorijume `docs`, `migrations`, `tests` i nove dokumente `README.md`, `CHANGELOG.md`, `ROADMAP.md`, `.gitignore`. (Ako pregledač ne prenese direktorijume, koristi Git postupak ispod.) Postojeće izvršne datoteke i konfiguraciju ne treba ponovo učitavati. Commit: `Organize documentation, migrations and tests`.
3. Provjeri da su novi direktorijumi i njihove datoteke stvarno objavljeni. Tek tada ukloni stare kopije navedene ispod, bez drugih brisanja. GitHub UI može zahtijevati zaseban commit po datoteci.
4. Otvori postojeći GitHub Pages link, provjeri prijavu, sačuvane pripreme, rezultate i pokreni probnu sesiju. Ne mijenjaj Pages konfiguraciju.

## Stare putanje koje se mogu ukloniti NAKON provjere novih

| Stara putanja | Sačuvano u |
|---|---|
| `QA-RESULTATI.txt` | `docs/archive/QA-RESULTATI.txt` |
| `QA-v050.txt` | `docs/archive/QA-v050.txt` |
| `UPUTSTVO-B2.txt` | `docs/archive/UPUTSTVO-B2.txt` |
| `UPUTSTVO-BRAND.txt` | `docs/archive/UPUTSTVO-BRAND.txt` |
| `UPUTSTVO-v052.txt` | `docs/archive/UPUTSTVO-v052.txt` |
| `UPUTSTVO.txt` | `docs/archive/UPUTSTVO.txt` |
| `supabase.sql` | `migrations/000-supabase.sql` |
| `test-interactions.cjs` | `tests/test-interactions.cjs` |
| `test-transport.cjs` | `tests/test-transport.cjs` |
| `test-v031.sql` | `tests/sql/test-v031.sql` |
| `tests/demo.cjs` | `tests/archive/demo-v010.cjs` |

README se zamjenjuje, stara verzija je u `docs/archive/README-v010.md`. Ne uklanjaj ostale datoteke. Posebno ne diraj `config.js`, `index.html`, JS/CSS, manifest, QR, logotipe i ikonice.

## Alternativa: jedan commit kroz Git

Kloniraj postojeći repozitorijum (ne kreiraj novi i ne briši `.git`). Provjeri `git status` i da je grana `main` ažurna. Kopiraj sadržaj novog ZIP-a u radni direktorijum, bez mijenjanja eventualnih novijih datoteka. Ukloni isključivo 11 starih putanja iz gornje tabele. Pregledaj `git status` i `git diff --stat`; zatim `git add -A`, `git diff --cached --stat`, `git commit -m "Organize documentation, migrations and tests"`, `git push origin main`. Ne koristi force-push. Ako je repozitorijum promijenjen nakon dostavljenog ZIP-a, prvo uskladi izmjene.

## Supabase

**Nema SQL instalacije za ovo spremanje.** Sve migracije su dokumentaciona/tehnička arhiva. Ne izvršavati ih ponovo. Studio se razvija odvojeno, na grani i testnoj bazi. Ovaj paket nije Studio kandidat.
