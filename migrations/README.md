# SQL migracije

**Za postojeći projekat: ne izvršavati ponovo radi ovog spremanja.** Ove skripte su istorijski originali, ne nova migracija. Izvršavanje stare skripte može zamijeniti noviju funkciju.

Za potpuno novu praznu testnu bazu, planirani redosljed je:

1. `000-supabase.sql`
2. `update-live-polls.sql`
3. `update-advance.sql`
4. `update-v020.sql`
5. `update-v021.sql`
6. `update-v022.sql` (opciono; 0.3.0 podržava 0.2.1 ili 0.2.2)
7. `update-v030.sql`
8. `update-v031.sql`
9. `update-v040.sql`
10. `update-v042.sql`
11. `update-v050.sql`
12. `update-v051.sql`
13. `update-v053.sql`

`000-supabase.sql` je originalni `supabase.sql` iz dostavljenog repozitorijuma, identičan bazi paketa 0.1.1. Verzije bez SQL izmjena nijesu navedene. Ovaj lanac nije ponovo izvršen na svježoj PostgreSQL/Supabase bazi u ovom auditu. Prvo testirati na zasebnom projektu, nikada naslijepo na produkciji. Studio migracije nijesu uključene.
