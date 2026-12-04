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
- **backend3 a 2 fois moins de CPU** que les autres. C'est voulu : un bon algo doit s'en rendre compte.
- Chaque test envoie **la même charge** (200 requêtes/s pendant 60 s) avec le même mélange :
  55 % lecture du fil, 25 % lecture d'un post, 15 % réactions, 5 % nouveaux posts.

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
  l'actualiser juste après avoir lancé chaque algo.

Agrandir la police des terminaux (sinon illisible en vidéo).
Faire une répétition complète **sans enregistrer** avant.

---

## 4. La vidéo (8 à 10 min)

### Intro (30 s)
nginx devant 3 backends, backend3 deux fois plus lent, même charge pour chaque algo.

### Un algo à la fois (environ 1 min 30 chacun)

Dans le terminal 1, une seule commande par algo :

```bash
bash scripts/demo.sh round_robin
bash scripts/demo.sh least_conn
bash scripts/demo.sh ip_hash
bash scripts/demo.sh random_least_conn
bash scripts/demo.sh least_conn_weighted
bash scripts/demo.sh hybrid
```

Chaque commande bascule nginx sur l'algo, lance le test de 60 s, puis affiche
le % de requêtes reçues par chaque backend.

Quoi montrer et dire :

1. **round_robin** — 33 / 33 / 33, mais backend3 est à fond dans `docker stats`, la latence monte sur le tableau de bord.
   « Il donne autant au serveur lent qu'aux autres. »
2. **least_conn** — la part de backend3 baisse toute seule, la latence est meilleure.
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
Conclure sur l'algo qui garde la meilleure latence avec une répartition cohérente.

---

## 5. Si besoin

| Problème | Solution |
|---|---|
| Une étape de `setup.sh` affiche ERREUR | Lire le message, corriger, relancer `bash scripts/setup.sh` |
| `demo.sh` dit « La stack ne répond pas » | `bash scripts/setup.sh` |
| Tout est lent même pour round_robin à faible charge | La machine est occupée : fermer les autres logiciels |
| Changer la charge ou la durée | `bash scripts/demo.sh least_conn 150 30s` |
| Lancer les 6 algos d'un coup, sans vidéo | `bash scripts/run-all.sh` (environ 8 min) |
| Voir les logs nginx en direct | `docker compose logs -f nginx` |
| Tout arrêter | `docker compose down` |

Les résultats sont dans `results/` : un rapport graphique par algo (`<algo>.html`)
et le tableau final (`comparaison.md`).