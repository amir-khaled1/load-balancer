# Guide : tester les 6 algos et faire la vidéo

Tout est déjà configuré. Pas de `.env`, pas de fichier à modifier :
on lance des commandes, on regarde, on commente.

---

## 0. À avoir sur la machine

- Docker (avec `docker compose`), lancé
- k6 : `k6 version` doit répondre (sinon, installation Ubuntu/WSL ci-dessous)
- python3 et curl (déjà présents sur Ubuntu/WSL en général)
- OBS Studio (gratuit) pour enregistrer l'écran

Installer k6 sur Ubuntu / WSL :

```bash
curl -fsSL https://dl.k6.io/key.gpg | sudo gpg --dearmor -o /usr/share/keyrings/k6-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/k6-archive-keyring.gpg] https://dl.k6.io/deb stable main" | sudo tee /etc/apt/sources.list.d/k6.list
sudo apt-get update && sudo apt-get install -y k6
```

Les ports **8080** (l'API) et **5665** (tableau de bord k6) doivent être libres.

---

## 1. Préparer (une seule fois, environ 2 à 5 min)

```bash
git pull
bash scripts/setup.sh
```

Le script vérifie les outils, repart d'une base neuve, démarre tout, attend le chargement
des données, puis teste l'API. Il doit finir par **« Tout est prêt. »**
S'il affiche une ligne **ERREUR**, il dit quoi faire.

---

## 2. Ce qu'on montre (à savoir pour commenter)

- nginx répartit les requêtes entre **3 instances** du backend : backend1, backend2, backend3.
- **backend3 a 2 fois moins de CPU** que les autres, comme une machine plus ancienne dans un parc.
- Chaque test est une **montée en charge** : le trafic monte de 50 à 1 500 requêtes/s en 90 s,
  avec le même mélange : 55 % lecture du fil, 25 % lecture d'un post, 15 % réactions, 5 % nouveaux posts.
- **L'idée à faire passer** : à faible trafic, tous les algos se valent. La différence apparaît
  quand le trafic approche la capacité des serveurs : on regarde **à quel moment chaque algo décroche**
  (la latence s'envole sur le tableau de bord).

| Algo | En une phrase |
|---|---|
| `round_robin` | Chacun son tour, sans regarder la charge |
| `least_conn` | Va au serveur qui a le moins de requêtes en cours |
| `ip_hash` | Même adresse IP → toujours le même serveur |
| `random_least_conn` | Tire 2 serveurs au hasard, garde le moins chargé |
| `least_conn_weighted` | least_conn + poids 2/2/1 (backend3 plus faible) |
| `hybrid` | Un algo par type de requête (fil, écritures, lectures) |

---

## 3. Disposer l'écran

```
┌──────────────────────────┬──────────────────────┐
│                          │  Terminal 2          │
│  Navigateur              │  live-dist.sh        │
│  http://localhost:5665   │  (barres par backend)│
│  (tableau de bord k6)    ├──────────────────────┤
│                          │  Terminal 3          │
│                          │  docker stats        │
├──────────────────────────┴──────────────────────┤
│  Terminal 1 : on lance chaque algo ici           │
└──────────────────────────────────────────────────┘
```

- **Terminal 2** : `bash scripts/live-dist.sh` (laisser tourner, Ctrl+C pour quitter)
- **Terminal 3** : `docker stats`
- **Navigateur** : `http://localhost:5665` — la page n'existe que **pendant** un test :
  l'ouvrir juste après avoir lancé chaque algo.
  **À la fin du test, fermer cet onglet** : k6 attend que l'onglet soit fermé avant de se terminer
  et d'afficher la répartition (sinon le terminal semble bloqué).

Agrandir la police des terminaux (sinon illisible en vidéo).
Faire une répétition complète **sans enregistrer** avant.

---

## 4. La vidéo (8 à 10 min)

### Intro (30 s)
nginx devant 3 backends, backend3 deux fois plus lent, même charge pour chaque algo.

### Un algo à la fois (environ 1 min 30 chacun)

Dans le terminal 1, une commande par algo, **une à la fois** :
taper la commande, ouvrir `localhost:5665`, commenter pendant le test (90 s),
**fermer l'onglet** quand la barre de progression est pleine,
attendre que la répartition s'affiche, puis passer à la suivante.
**Ne pas coller les 6 lignes d'un coup.**

```bash
bash scripts/demo.sh round_robin
bash scripts/demo.sh least_conn
bash scripts/demo.sh ip_hash
bash scripts/demo.sh random_least_conn
bash scripts/demo.sh least_conn_weighted
bash scripts/demo.sh hybrid
```

Chaque commande bascule nginx sur l'algo, lance la montée en charge (90 s), puis affiche
le % de requêtes reçues par chaque backend.

Sur le tableau de bord, regarder surtout le graphique **Request duration** (latence) en même
temps que **Request rate** (trafic) : noter à quel trafic la latence commence à grimper.

Quoi montrer et dire :

1. **round_robin** — reste à 33 / 33 / 33 du début à la fin. Quand le trafic monte, backend3 est à fond
   dans `docker stats` alors que les autres ont de la marge, et la latence s'envole **en premier**.
   « Il donne autant au serveur lent qu'aux autres : le plus faible fait tomber tout le système. »
2. **least_conn** — au début 33 / 33 / 33, puis la part de backend3 baisse quand il se remplit.
   La latence décolle **beaucoup plus tard** : il ne sature que quand les 3 serveurs sont pleins.
   « Il regarde combien de requêtes chaque serveur est en train de traiter. »
3. **ip_hash** — un seul backend reçoit 100 %.
   « k6 envoie tout depuis une seule adresse IP, donc tout va sur un serveur : c'est la limite de cet algo. »
4. **random_least_conn** — proche de least_conn.
   « Même efficacité, plus robuste quand il y a plusieurs répartiteurs. »
5. **least_conn_weighted** — environ 40 / 40 / 20.
   « On indique la puissance de chaque serveur avec des poids, et least_conn corrige en plus. »
6. **hybrid** — après le test, lancer :
   ```bash
   bash scripts/demo-affinity.sh
   ```
   On voit chaque utilisateur toujours renvoyé vers le **même** backend pour ses écritures,
   alors que les lectures tournent backend1 → 2 → 3.
   « Chaque type de requête a son propre algo. »

### Conclusion (1 min)

```bash
python3 scripts/compare.py
```

Le tableau des 6 algos s'affiche : requêtes/s, latence p95/p99, erreurs, % par backend.
Conclure : avec le même matériel, les algos qui tiennent compte de la charge (least_conn et ses
combinaisons) encaissent plus de trafic avant de saturer, avec moins d'erreurs et une latence plus basse.

---

## 5. Si besoin

| Problème | Solution |
|---|---|
| Une étape de `setup.sh` affiche ERREUR | Lire le message, corriger, relancer `bash scripts/setup.sh` |
| `demo.sh` dit « La stack ne répond pas » | `bash scripts/setup.sh` |
| Le test est fini mais le terminal semble bloqué | Fermer l'onglet `localhost:5665` dans le navigateur |
| Tout est lent même pour round_robin à faible charge | La machine est occupée : fermer les autres logiciels |
| Tout casse dès le début de la montée | Réduire le maximum : `bash scripts/demo.sh round_robin 800` |
| Rien ne casse, même round_robin | Augmenter le maximum : `bash scripts/demo.sh round_robin 2500` |
| Changer la durée de la montée | `bash scripts/demo.sh least_conn 1500 120s` |
| Lancer les 6 algos d'un coup, sans vidéo | `bash scripts/run-all.sh` (environ 11 min) |
| Voir les logs nginx en direct | `docker compose logs -f nginx` |
| Tout arrêter | `docker compose down` |

Les résultats sont dans `results/` : un rapport graphique par algo (`<algo>.html`)
et le tableau final (`comparaison.md`).
