# Privatnost i sigurnost

- Repozitorijum je javan. Frontend konfiguracija koristi javni publishable ključ, namijenjen klijentskoj aplikaciji; ne zamjenjuje kontrolu pristupa na serveru. Ne čuvaj secret/service_role ključeve, lozinke, JWT sesije, izvještaje sa stvarnim odgovorima ili povjerljive prezentacije u repozitorijumu.
- SQL koristi privatnu šemu, RLS i RPC funkcije. Voditeljske funkcije treba provjeriti na testnoj bazi za vlasnika, drugog voditelja i anonimnog učesnika. Prisustvo kontrola u kodu nije dokaz da su pravilno postavljene u produkciji.
- Učesnici nemaju naloge; koriste privremene/pseudonimne ključeve. Ne predstavljati to kao garantovanu anonimnost ili zaštitu od višestrukog glasanja na različitim uređajima.
- Isključi javnu registraciju voditelja. Nalozi su odvojeni; zajedničko vlasništvo nije implementirano.
- Ne prikazuj skrivene rezultate prije otkrivanja; testiraj direktni javni RPC i projektor. Privatne bilješke ne smiju biti dio javnog prikaza.
- Informiši učesnike o obradi i čuvanju podataka; izbjegavaj osjetljive podatke. Brisanje sesije može obrisati povezane odgovore.

## Obim ove provjere

Pregled trenutnog ZIP-a i izvornog koda, ne Git istorije, Supabase konfiguracije, logova, sačuvanih podataka ili kompletnog sigurnosnog audita. Ako je privatni ključ ikada objavljen, uklanjanje datoteke nije dovoljno: rotiraj/revokuj ključ i provjeri istoriju i pristup.
