# Testiranje

Iz root-a repozitorijuma, Node.js 22:

```sh
node tests/check-repo.cjs
node tests/test-transport.cjs
node tests/test-interactions.cjs
node tests/test-v051.cjs
```

Bez npm instalacije. Cumulativni test 0.5.1 provjerava i ranije interakcije. Testovi koriste simulirano lokalno skladište i mrežne odgovore; nijesu produkcijski end-to-end testovi. `tests/sql/` sadrži istorijske SQL testove za odgovarajuće verzije; pokretati na zasebnoj testnoj bazi nakon pregleda, ne na aktivnoj sesiji. `tests/archive/` sadrži stare testove radi istorije; `demo-v010.cjs` nije kompatibilan sa sadašnjim kodom i nije dio aktivne provjere.

Prije radionice provjeri: prijavu, svoje i tuđe sesije (kontrola pristupa), postojeće pripreme, dva telefona, projektor, skrivanje rezultata, ponavljanje i izvoz, prekid veze i ponovno povezivanje. Test opterećenja nije zamijenjen lokalnim testom.
