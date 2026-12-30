<p align="center"><img src="docs/images/logo.png" width="120" alt="Logo de VoiceAction"></p>
<h1 align="center">VoiceAction</h1>
<p align="center"><b>Parle à ton Mac. Une IA locale comprend, clique, écrit et vérifie que ça a marché.</b></p>
<p align="center"><a href="README.md">English version</a> · MIT · macOS 26 ou plus · puce Apple · prototype</p>

![Accueil de VoiceAction](docs/images/accueil.png)

## Pourquoi ce projet est public

Ce projet fait déjà de vraies choses, mais il n'est pas fini, et il est devenu trop complexe pour que je l'emmène plus loin seul avec le temps que j'ai. Plutôt que de le laisser dormir sur mon Mac, je l'ouvre. **Je suis curieux de voir si d'autres arrivent à aller plus loin que moi.**

Je pense aussi qu'il peut bien compléter [FreeFall](https://github.com/walidboulanouar/freefall), l'alternative open source à Skydive d'OpenAI. FreeFall est devant pour la vitesse, la finition et la communauté. VoiceAction a exploré une autre route : tout sur des IA locales, avec une règle stricte, prouver chaque geste. Prenez les idées, prenez le code, mélangez ce qui sert.

## La différence : l'IA locale d'abord

| | Skydive (OpenAI) | FreeFall | VoiceAction |
|---|---|---|---|
| Code ouvert | Non | Oui (MIT) | Oui (MIT) |
| IA utilisées | OpenAI seulement | Au choix, en ligne par défaut (GPT-6.1 Terra), locale possible | **Construit et testé sur des IA locales** |
| Où va ton écran | Chez OpenAI | Chez l'IA que tu choisis | Reste sur tes Macs par défaut |
| Comment ça clique | Vue en direct de l'écran | Boutons lus par le Mac, ou points de l'image | Boutons numérotés d'abord ; un clic à l'image existe en dernier recours |
| Maturité | Produit commercial | Jeune, très actif | Prototype personnel |

*Colonnes Skydive et FreeFall : d'après la documentation de FreeFall et la presse, décembre 2026. Corrections bienvenues.*

**On n'a jamais mesuré les très grosses IA, les plus intelligentes.** Tous les scores plus bas viennent d'IA locales qui tiennent sur un Mac de 16 Go ou de 128 Go. Jusqu'où va le même système avec une IA de pointe comme cerveau ? Je ne sais pas. C'est le premier essai que j'aimerais voir quelqu'un faire, et la [porte MCP](plugins/voiceaction/README.md) est là pour ça.

## Comment ça marche

```mermaid
flowchart LR
  V["Ta voix"] --> E["Oreille<br/>voix vers texte"]
  E --> C["Cerveau<br/>IA locale + vision"]
  C --> B["Bras<br/>VoiceAction (Swift)"]
  B --> M["Les apps du Mac"]
  M -- "ce qu'il y a à l'écran" --> C
  B -- "preuve ou échec" --> C
  C --> P["Voix<br/>texte vers voix"]
  X["Une autre IA par MCP<br/>Claude Code, Codex…"] --> B
```

- **Les bras** (`app/VoiceAction`, en Swift) lisent une fenêtre par l'Accessibilité du Mac, en font une courte liste numérotée (`#12 lien « Drafts »`), font **un** geste, puis relisent la fenêtre. Un clic ne compte que si l'écran le prouve.
- **Le cerveau** s'appelle **Ana** (`app/Ana`, en Python). Elle écoute, choisit le geste suivant, regarde une image de la fenêtre quand la liste ne suffit pas, et répond à voix haute.
- **La porte** (`plugins/voiceaction`) laisse une autre IA se servir des mêmes bras par MCP, avec les mêmes protections.

## Ce que ça sait faire

- **Apps et sites :** ouvrir une app ou un site dit de plein de façons, chercher, cliquer, défiler, revenir, ouvrir un onglet.
- **Formulaires et menus :** remplir un champ, cocher une case, trier, choisir dans une liste, fermer un bandeau de cookies ou une fenêtre.
- **Mail (Gmail) :** ouvrir un message par son expéditeur ou son sujet, préparer une réponse ou un brouillon, joindre un document.
- **Messages :** préparer un message WhatsApp pour un contact autorisé, et l'envoyer seulement après ton « oui » à voix haute.
- **Le quotidien :** Spotify, minuteurs, heure et date, calculs.
- **N'importe quelle app du Mac :** lire ses menus, dresser la liste des actions possibles, puis retenir celles qui ont marché.
- **Les gros travaux :** les confier à Claude, ou laisser une autre IA piloter le Mac geste par geste.

Les ordres directs marchent en français et en anglais. Ana, elle, parle français.

![Rubrique Consignes](docs/images/consignes.png)

### Elle apprend, un geste prouvé à la fois

Chaque app et chaque site a sa liste d'actions. Une action devient « sûre » seulement quand VoiceAction l'a vue réussir. On peut retirer celles qu'on veut.

![Rubrique Apprentissage](docs/images/apprentissage.png)

### Elle demande avant tout geste sérieux

Envoyer, supprimer, appeler et partager sont éteints au départ. Quand on en allume un, VoiceAction lit elle-même à voix haute le destinataire et le texte entier, puis attend le « oui ». L'IA ne peut jamais dire oui à ta place, et ne tape jamais un mot de passe ni une carte.

**Ce qui peut sortir du Mac :** un nom d'artiste cherché sur Deezer quand tu demandes une musique du même genre, ce que tu confies à Claude, et un essai de vision en ligne (OpenRouter), éteint au lancement et qui demande ta propre clé.

![Gestes protégés](docs/images/envois.png)

### Le cerveau se change

Il n'y a pas encore de bouton, mais un seul fichier suffit pour prendre une autre IA locale, ou une plus grosse qui tourne sur un deuxième Mac. Si ce Mac est éteint, une IA plus petite prend le relais.

![Rubrique Cerveau](docs/images/cerveau.png)

## Les IA locales testées, et les meilleures

Mesuré en décembre 2026 sur mes propres essais, qui sont courts. À lire comme un classement, pas comme des notes universelles.

**Cerveau et yeux**

| IA | Où | Comprendre la demande (/66) | Trouver le bouton dans la liste (/25) | Le trouver sur l'image (/25) |
|---|---|---|---|---|
| **Qwen 4 35B-A3B** (la meilleure) | Mac 128 Go | 54 | **25** | **25** |
| Qwen 3.5 122B | Mac 128 Go | **57** | **25** | 24 |
| Qwen 3.5 35B | Mac 128 Go | 46 | 19 | 23 |
| **Gemma 4 12B** (la meilleure sur 16 Go) | Mac 16 Go | 54 | 24 | 19 |
| Nemotron 3.5 Bolt E4B | Mac 16 Go | 45 | 22 | pas testé |
| Gemma 4 E4B | Mac 16 Go | 41 | 21 | pas testé |
| Sico-GUI 9B | Mac 16 Go | 37 | 20 | 20 |
| Qwen 3.5 4B (installée par défaut) | Mac 16 Go | 33 | 16 | 19 |

**Oreille** (30 phrases lues par une personne, en français, au micro d'un Mac)

| IA | Mots faux | Noms bien entendus |
|---|---|---|
| **Cohere Transcribe 2.0** (la meilleure) | **15,8 %** | **35 / 36** |
| Whisper large-v3-turbo | 22,3 % | 31 / 36 |
| Cohere Transcribe 2.0 nano | 23,9 % | 30 / 36 |
| Parakeet TDT 0.6B v3 | 28,3 % | 28 / 36 |

**Voix :** Pocket TTS (Kyutai), premier son en 0,1 s environ.

## Où ça en est vraiment

Version 0.31.1, meilleur réglage local, sur de vrais sites. Les demandes étaient données par écrit ; la chaîne complète avec un micro en direct n'a pas été mesurée.

| Essai | Résultat |
|---|---|
| Ouvrir un site, dit de plein de façons (version 0.30.2) | 26 / 28 |
| Menus, filtres, cases, quantités | 17 / 22 |
| Parcours complets (chercher, ouvrir, choisir, panier) | **10 / 16** |

Une demande sur deux prend plus de 11 secondes environ, et la plus longue a dépassé la minute. C'est lent. Ce qui rate encore :

- « Ouvre le premier résultat » : les 6 parcours ratés sont tous de ce genre.
- Les pages qui ouvrent un panneau après un clic : le cerveau sait que « la page a changé », pas *ce qui* a changé.
- Les boucles : elle peut cliquer, défiler, puis recliquer au même endroit.
- La mémoire : elle retient des musiques et des noms d'apps, pas ce que tu lui dis sur toi.

## Anna, le personnage : une simple ébauche

L'idée : un visage sur le bureau, qui écoute, réfléchit et parle avec toi. Ce qui existe aujourd'hui est un **prototype en mode dégradé** : de courtes vidéos faites par IA, détourées et jouées en boucle dans une fenêtre transparente. Les lèvres ne suivent pas les mots, l'image est peu nette et les cheveux sont coupés en haut. C'était trop compliqué pour moi de le faire bien, et il y a beaucoup de progrès à faire.

![Anna, le personnage à l'état d'ébauche](docs/images/anna-etats.png)

Ces images montrent seulement la direction. Les vidéos ne sont pas dans le dépôt ; le code de la fenêtre y est (`app/Personnage`, `CharacterPanel.swift`), donc chacun peut mettre son personnage. Anna est un personnage inventé, fait par IA : ce n'est pas une vraie personne.

## Par où commencer pour aller plus loin

1. **Brancher une IA beaucoup plus intelligente** et refaire les mêmes essais. Quelle part du retard vient du cerveau, et quelle part du système ?
2. **Dire au cerveau ce qui a changé.** VoiceAction calcule déjà les boutons apparus et disparus (`changes(since:)` dans `AssistantScene.swift`) ; le pilote de `raccords.py` ne s'en sert pas encore. FreeFall, si.
3. **Lui dire que la page continue plus bas.** Ce signal est resté éteint dans 140 décisions sur 144.
4. **Casser les boucles** comme FreeFall : repérer le geste répété, dire pourquoi il a raté, le sauter.
5. **Envoyer l'image avec la liste** pour « le premier » ou « le deuxième ».
6. **Transcrire pendant le silence** de fin de phrase, pour répondre plus tôt.
7. **Relier les deux projets :** les preuves et les autorisations de VoiceAction dans FreeFall, ou le planificateur de FreeFall au-dessus des bras de VoiceAction.

## Essayer

Il faut un Mac à puce Apple, macOS 26 ou plus et Xcode 26 ou plus. Les étapes sont dans [docs/INSTALLATION.md](docs/INSTALLATION.md) (en anglais et en français). Il faudra bricoler : le projet a été fait pour un seul Mac, et l'installation complète sur un Mac neuf n'a pas été testée.

Les commentaires du code sont en français et racontent les essais. « Alex » et les autres personnes citées sont inventés.

Je peux être lent à répondre. Les copies du projet sont bienvenues, et dites-moi ce que vous en avez fait.

## Remerciements et licence

MIT, voir [LICENSE](LICENSE). VoiceAction s'appuie sur [Peekaboo](https://github.com/openclaw/Peekaboo) et AXorcist de Peter Steinberger (MIT, dans `vendor/`), llama.cpp et whisper.cpp (MIT), et Pocket TTS de Kyutai (code MIT, modèle CC BY 4.0). Les modèles se téléchargent à part et gardent leur licence. VoiceAction n'est lié ni à OpenAI, ni à FreeFall, ni aux apps qu'il pilote.
