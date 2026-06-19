import math, random, matplotlib.pyplot as plt

# ============================================================
# GRA: Kółko i Krzyżyk
# Plansza: lista 9 liczb  0=puste  1=X  2=O
#
#  0 | 1 | 2
# ---+---+---
#  3 | 4 | 5
# ---+---+---
#  6 | 7 | 8
# ============================================================

LINIE = [(0,1,2),(3,4,5),(6,7,8),(0,3,6),(1,4,7),(2,5,8),(0,4,8),(2,4,6)]

def zwyciezca(p):
    for a,b,c in LINIE:
        if p[a]==p[b]==p[c]!=0: return p[a]
    return 0

def koniec(p):
    return zwyciezca(p)!=0 or 0 not in p

def ruchy(p):
    return [i for i in range(9) if p[i]==0]

def zagraj(p, ruch, gracz):
    q = p[:]; q[ruch] = gracz; return q

def pokaz(p):
    s = {0:'.', 1:'X', 2:'O'}
    for r in range(3):
        print(' | '.join(s[p[r*3+k]] for k in range(3)))
        if r<2: print('--+---+--')
    print()

# ============================================================
# MCTS – cztery fazy
# Drzewo przechowujemy jako listę słowników (węzłów)
# ============================================================

def nowy_wezel(plansza, gracz, rodzic=-1, akcja=-1):
    return {
        'plansza': plansza,
        'gracz': gracz,        # gracz który właśnie zagrał
        'rodzic': rodzic,
        'akcja': akcja,
        'wizyty': 0,
        'wygrane': 0.0,
        'dzieci': [],
        'do_zbadania': ruchy(plansza)[:]  # ruchy do wypróbowania
    }

def ucb(w, wizyty_rodzica, c=1.41):
    if w['wizyty'] == 0: return float('inf')
    return w['wygrane']/w['wizyty'] + c*math.sqrt(math.log(wizyty_rodzica)/w['wizyty'])

def mcts(plansza, gracz, iteracje=500):
    drzewo = [nowy_wezel(plansza, 3-gracz)]  # korzeń

    for _ in range(iteracje):

        # --- FAZA 1: SELEKCJA ---
        idx = 0
        while (drzewo[idx]['dzieci'] and
               not drzewo[idx]['do_zbadania'] and
               not koniec(drzewo[idx]['plansza'])):
            idx = max(drzewo[idx]['dzieci'],
                      key=lambda c: ucb(drzewo[c], drzewo[idx]['wizyty']))

        # --- FAZA 2: EKSPANSJA ---
        w = drzewo[idx]
        if w['do_zbadania'] and not koniec(w['plansza']):
            ruch = w['do_zbadania'].pop()
            nast = 3 - w['gracz']
            dziecko = nowy_wezel(zagraj(w['plansza'], ruch, nast), nast, idx, ruch)
            nowy_idx = len(drzewo)
            drzewo.append(dziecko)
            drzewo[idx]['dzieci'].append(nowy_idx)
            idx = nowy_idx

        # --- FAZA 3: SYMULACJA ---
        b = drzewo[idx]['plansza'][:]
        p = 3 - drzewo[idx]['gracz']
        while not koniec(b):
            b = zagraj(b, random.choice(ruchy(b)), p)
            p = 3 - p
        wynik = zwyciezca(b)

        # --- FAZA 4: PROPAGACJA WSTECZNA ---
        i = idx
        while i != -1:
            drzewo[i]['wizyty'] += 1
            if wynik == drzewo[i]['gracz']:    drzewo[i]['wygrane'] += 1
            elif wynik == 0:                   drzewo[i]['wygrane'] += 0.5
            i = drzewo[i]['rodzic']

    # Najlepszy ruch = dziecko z największą liczbą wizyt
    najlepszy = max(drzewo[0]['dzieci'], key=lambda c: drzewo[c]['wizyty'])
    return drzewo[najlepszy]['akcja'], drzewo

# ============================================================
# PRZYKŁADY – różne plansze
# ============================================================

PLANSZE = [
    ("Pusta plansza – X zaczyna",
     [0, 0, 0,
      0, 0, 0,
      0, 0, 0], 1),

    ("X wygrywa ruchem w kom. 6\n  X|.|.\n  X|O|.\n  ?|O|.",
     [1, 0, 0,
      1, 2, 0,
      0, 2, 0], 1),

    ("O musi zablokować kom. 1\n  X|?|X\n  .|O|.\n  .|.|.",
     [1, 0, 1,
      0, 2, 0,
      0, 0, 0], 2),
]

fig, osie = plt.subplots(1, len(PLANSZE), figsize=(5*len(PLANSZE), 4))

for idx, (opis, plansza, gracz) in enumerate(PLANSZE):
    print("=" * 45)
    print(opis)
    pokaz(plansza)

    akcja, drzewo = mcts(plansza, gracz=gracz, iteracje=500)
    gracz_str = "X" if gracz == 1 else "O"
    print(f"MCTS zaleca ruch dla {gracz_str}: komórka {akcja}")
    pokaz(zagraj(plansza, akcja, gracz))

    dzieci = drzewo[0]['dzieci']
    osie[idx].bar(
        [f"Kom.{drzewo[c]['akcja']}" for c in dzieci],
        [drzewo[c]['wizyty'] for c in dzieci],
        color='steelblue'
    )
    osie[idx].set_title(f"Scenariusz {idx+1} ({gracz_str}→{akcja})", fontsize=10)
    osie[idx].set_ylabel('Odwiedziny')

plt.tight_layout()
plt.savefig('mcts_wyniki.png')
plt.show()
