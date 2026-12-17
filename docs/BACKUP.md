# Backup i povratak

Prije nadogradnje sačuvaj GitHub commit/tag i originalni ZIP. GitHub ZIP ne sadrži Git istoriju niti Supabase podatke. Posebno izvezi važne rezultate iz aplikacije i, za potpuni backup baze, koristi podržani Supabase/PostgreSQL postupak izvoza prema dostupnim ovlašćenjima. Backup baze čuvaj privatno, ne u repozitorijumu.

Za ovu reorganizaciju baza se ne mijenja. Povratak je vraćanje prethodnog Git commita. Ako koristiš GitHub UI, možeš vratiti originalne datoteke iz ZIP-a; kod budućih SQL migracija povratak frontenda ne vraća automatski strukturu baze. Za SQL promjene pripremi i testiraj posebnu strategiju oporavka.
