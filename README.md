<p align="center"><img src="logo.svg" alt="Što veliš?" width="240"></p>

# Što veliš? — v0.5.5

**Niko nije samo publika.**

Sopstveni alat za interaktivne radionice, seminare, dijalog i zajedničko učenje. Bez obavezne pretplate ili instaliranja aplikacije za učesnike. Troškovi hostinga zavise od kvota i uslova korišćenih servisa.

[Otvori aplikaciju](https://pledge2025.github.io/sto-velis/)

## Što možemo danas

- Ankete (jedan ili više odgovora), kviz, Word cloud, otvoreni odgovor, skala, rangiranje, razvrstavanje kartica, Stani na crtu, Ovo ili ono.
- Alati tokom sesije: Brzo pitanje, Pogodi većinu, Ponovi i uporedi, Spreman da objasnim, Mapa argumenata i privatne bilješke moderatora.
- Odvojeni voditeljski, učesnički i projektorski prikaz; QR kod, kontrola otkrivanja rezultata, probni režim.
- Pripreme na nalogu, katalog interakcija, predlošci, sesije, analitika i izvoz rezultata (Excel, CSV, PDF kroz štampu, PNG; provjeriti podršku po tipu pitanja).

## Moduli

| Modul | Status |
|---|---|
| Live | Radna verzija 0.5.5 |
| Dialogue | Radna verzija 0.5.5 |
| Studio | Odvojeni razvojni kandidat 0.6.5; nije dio ovog repozitorijuma |
| MiniLab | Planirano |
| NarrativeLab | Planirano |

## Dokumentacija

- [Uputstvo za voditelje](docs/USER-GUIDE.md)
- [Instalacija i konfiguracija](docs/INSTALL.md)
- [Baza i SQL migracije](migrations/README.md)
- [Testiranje](tests/README.md)
- [Privatnost i sigurnost](docs/SECURITY.md)
- [Backup i povratak](docs/BACKUP.md)
- [Održavanje repozitorijuma](docs/MAINTENANCE.md)
- [Istorija verzija](CHANGELOG.md) · [Plan razvoja](ROADMAP.md)

## Tehnička osnova

Statička web aplikacija (HTML/CSS/JavaScript), GitHub Pages i Supabase. Nema obaveznog build koraka niti novih paketa za izvršavanje. `index.html` i sve datoteke od kojih zavisi aplikacija zadržavaju originalne putanje. Lokalna proba ne sinhronizuje različite uređaje. Za online rad koristi se namjenski Supabase projekat.

## Status i ograničenja

Lokalni testovi ne zamjenjuju provjeru produkcijske baze, fizičkih uređaja i opterećenja. Učesnici nemaju lične naloge; anonimni ključ smanjuje duplo glasanje u istom pregledaču, ali ne garantuje jedinstvenu osobu. Nije sistem za formalno glasanje. Ne unositi povjerljive ili lične podatke bez odgovarajućih mjera zaštite.

Treće strane: [THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt). Licenca za sopstveni kod nije definisana ovim spremanjem.
