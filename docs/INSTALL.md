# Instalacija i konfiguracija

## Postojeći projekat

Ovo spremanje nije nova funkcionalna verzija. Ne mijenjaj `config.js` ili Supabase. Ne izvršavaj arhivirane migracije. Aplikacija i dalje prikazuje v0.5.5; SQL verziju ne možemo utvrditi iz ZIP-a. Ako ranije nije primijenjen `update-v053.sql`, provjeri zasebno stanje baze prije primjene.

## Nova instalacija (samo namjenski, prazan projekat)

1. Kreiraj namjenski Supabase projekat. Primijeni SQL redom iz [migracija](../migrations/README.md), zaustavi se na svakoj grešci.
2. U Authentication → Users kreiraj potvrđene voditeljske naloge. Isključi javne registracije i anonimne Auth naloge; učesnici ne koriste Supabase Auth.
3. U `config.js` upiši URL i javni publishable ključ svog projekta. Nikad secret/service_role ključ ili lozinku.
4. Objavi root repozitorijuma putem GitHub Pages (main, /root); `index.html` i zavisnosti ostaju u root-u.
5. Izvrši [provjere](../tests/README.md). Ne objavljuj neprovjerenu migraciju u aktivnoj sesiji.

## Lokalna proba

Na kopiji repozitorijuma bez produkcijske konfiguracije postavi `window.STO_CONFIG = {};` u `config.js` i pokreni `python -m http.server 8000` iz root-a. Otvori http://localhost:8000. Ne objavljuj tu izmijenjenu konfiguraciju na `main`. Lokalni režim je za demonstraciju u istom pregledaču, ne za fizički odvojene uređaje.
