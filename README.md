# Граф знань для рекомендаційної системи

- **Дані:** MovieLens 1M — 6 040 користувачів, 3 883 фільми, 1 000 209 оцінок
- **База:** Neo4j 5.18 у Docker (варіант A)

## Запуск

```bash
# Завантажити ml-1m.zip з https://grouplens.org/datasets/movielens/1m/ і розпакувати в корінь проєкту (папка ml-1m/)

# Конвертація .dat → .csv (результат — у папці import/)
python3 convert.py

# Запуск Neo4j
docker compose up -d
```

Відкрити http://localhost:7474 (логін `neo4j`, пароль `password123`) і по черзі виконати запити з:
1. `queries/part2_load.cypher`
2. `queries/part3.cypher`
3. `queries/part4_supernodes.cypher`

---

## Частина 1. Схема графа

```
                  (Genre {name})
                        ▲
                        │ HAS_GENRE
                        │
(User {userId, gender, age, occupation}) ──RATED {rating, timestamp}──▶ (Movie {movieId, title, year})
```

| Вузол | Властивості | Кількість |
|---|---|---|
| `User` | userId, gender, age, occupation | 6 040 |
| `Movie` | movieId, title, year | 3 883 |
| `Genre` | name | 18 |

| Ребро | Напрямок | Властивості |
|---|---|---|
| `RATED` | User → Movie | rating (1–5), timestamp |
| `HAS_GENRE` | Movie → Genre | — |

### Чому залишила модель з підказки щодо структури

Було розглянуто кілька змін:

| Варіант | Чому ні |
|---|---|
| `Occupation` (професія) як окремий вузол | Професій 21, тому кожен такий вузол мав би ~300 користувачів і був би супервузлом; також жоден запит не шукає за професією. |
| `AgeGroup` (вікова група) як вузол | Груп лише 7 — аналогічно, був би ще один супервузол. Вік зручно фільтрувати як властивість `u.age`. |
| `Year` (рік фільму) як вузол | Рік краще використовувати для фільтра (`m.year > 1990`), окремий вузол нічого не дає. |
| Поштовий індекс `zip` | Не використовується в жодному запиті. |
| `Rating` як окремий вузол | Відповідь на питання 2 нижче. |

В результаті, було зроблено вузли там, де це потрібно для обходу графа (користувачі, фільми, жанри), а решту - залишила властивостями.

### Питання

**1. Які сутності стали вузлами, а які — ребрами? Чому?**

Вузли - те до чого ми звертаємось у запитах: користувачі, фільми, жанри. Ребра — зв'язки між ними: користувач **оцінив** фільм, фільм **належить** до жанру.

**2. Оцінка — це ребро `RATED` чи окремий вузол `Rating`?**

Я обрала як **ребро** `(User)-[:RATED {rating, timestamp}]->(Movie)`.
- **Плюси ребра:** оцінка пов'язує рівно одного користувача з одним фільмом, тож ребро описує її більш природньо. В результаті - запити коротші: `(u)-[:RATED]->(m)` замість `(u)-[:GAVE]->(:Rating)-[:FOR]->(m)`, граф менший та обхід швидший.
- **Плюси вузла:** якщо до оцінки треба приєднати щось ще (текстовий відгук, лайки інших користувачів тощо). В такому випадку до ребра не можна провести інше ребро, а ось до вузла — можна.

Для MovieLens оцінка — це лише число і час, тому **ребра цілком достатньо**.

**3. Чому жанри фільму вигідніше зберігати як окремі вузли (Genre), а не як список у властивості вузла Movie?**
- **Пошук за жанром через граф.** `(:Genre {name:'Thriller'})<-[:HAS_GENRE]-(m)` Neo4j знаходить вузол жанру і йде лише по його ребрах. А зі списком довелося б перевіряти кожен з 3 883 фільмів.
- **Легко рахувати статистику по жанрах** (запит 4) і шукати схожі фільми через спільний жанр.

---

## Частина 2. Завантаження даних

Файл `queries/part2_load.cypher`.

**1. Індекси**
```cypher
CREATE CONSTRAINT user_id IF NOT EXISTS FOR (u:User) REQUIRE u.userId IS UNIQUE;
```
Так само для `Movie.movieId` і `Genre.name`. Обмеження унікальності автоматично створює індекс. Створюємо **до** завантаження це прискорить пошук вузлів при створенні зв’язків. `IF NOT EXISTS` — щоб скрипт можна було запускати повторно.

**2. Користувачі**
```cypher
LOAD CSV WITH HEADERS FROM 'file:///users.csv' AS row
MERGE (u:User {userId: toInteger(row.userId)})
SET u.gender = row.gender, u.age = toInteger(row.age), u.occupation = toInteger(row.occupation);
```

**3. Фільми і жанри**
```cypher
LOAD CSV WITH HEADERS FROM 'file:///movies.csv' AS row
MERGE (m:Movie {movieId: toInteger(row.movieId)})
SET m.title = trim(substring(row.title, 0, size(row.title) - 7)),
    m.year = toInteger(substring(row.title, size(row.title) - 5, 4))
WITH m, row
UNWIND split(row.genres, '|') AS genreName
MERGE (g:Genre {name: genreName})
MERGE (m)-[:HAS_GENRE]->(g);
```
Назва в датасеті: `Toy Story (1995)` - розділяємо її на `title = "Toy Story"` і `year = 1995`.

**4. Оцінки — батчами**
```cypher
CALL apoc.periodic.iterate(
  "LOAD CSV WITH HEADERS FROM 'file:///ratings.csv' AS row RETURN row",
  "MATCH (u:User {userId: toInteger(row.userId)})
   MATCH (m:Movie {movieId: toInteger(row.movieId)})
   MERGE (u)-[r:RATED]->(m)
   SET r.rating = toInteger(row.rating), r.timestamp = toInteger(row.timestamp)",
  {batchSize: 10000, parallel: false}
);
```
`apoc.periodic.iterate` ділить роботу на батчі по 10 000 рядків, де кожен батч — окрема транзакція.

**Результат:** 101 батч, без помилок.

| Перевірка | Результат |
|---|---|
| Користувачі | 6 040 |
| Фільми | 3 883 |
| Жанри | 18 |
| Оцінки | 1 000 209 |

![Завантаження](screenshots/part2_load.png)

---

## Частина 3. Запити

Файл `queries/part3.cypher`.

### Запит 1. Трилери з середнім рейтингом вище 4.0
```cypher
MATCH (:Genre {name: 'Thriller'})<-[:HAS_GENRE]-(m:Movie)<-[r:RATED]-(:User)
WITH m, avg(r.rating) AS avgRating, count(r) AS numRatings
WHERE avgRating > 4.0 AND numRatings >= 20
RETURN m.title AS title, m.year AS year, round(avgRating, 2) AS avgRating, numRatings
ORDER BY avgRating DESC;
```
- Починаємо з жанру Thriller, переходимо до фільмів цього жанру, а від них — до оцінок.
- `WITH` групує оцінки по фільму і рахує середнє.
- Умова `numRatings >= 20` прибирає фільми з 1–2 оцінками (щоб відсіяти фільми з малою кількістю оцінок).

![Запит 1](screenshots/part3_q1.png)

### Запит 2. Користувачі, які поставили 5 більш ніж 50 фільмам
```cypher
MATCH (u:User)-[r:RATED]->(:Movie)
WHERE r.rating = 5
WITH u, count(r) AS fives
WHERE fives > 50
RETURN u.userId AS userId, u.gender AS gender, u.age AS age, fives
ORDER BY fives DESC;
```
- Беремо лише оцінки 5, рахуємо їх для кожного користувача і залишаємо тих, у кого більше 50.
- Перший `WHERE` фільтрує ребра, другий — вже пораховані суми.

![Запит 2](screenshots/part3_q2.png)

### Запит 3. Знайти фільми, які обидва користувачі (наприклад, userId=1 і userId=2) оцінили високо (рейтинг ≥ 4)
```cypher
MATCH (u1:User {userId: 1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User {userId: 2})
WHERE r1.rating >= 4 AND r2.rating >= 4
RETURN m.title AS title, r1.rating AS user1Rating, r2.rating AS user2Rating
ORDER BY title;
```
- користувач 1 → фільм ← користувач 2.
- Neo4j знаходить обох користувачів за індексом і шукає фільми, до яких ведуть ребра від обох.

![Запит 3](screenshots/part3_q3.png)

### Запит 4. Знайти жанри, чиї фільми стабільно отримують високі оцінки — середній рейтинг і кількість оцінок
```cypher
MATCH (g:Genre)<-[:HAS_GENRE]-(:Movie)<-[r:RATED]-(:User)
RETURN g.name AS genre,
       round(avg(r.rating), 2) AS avgRating,
       count(r) AS numRatings,
       round(stDev(r.rating), 2) AS stdDev
ORDER BY avgRating DESC;
```
- Для кожного жанру збираємо всі оцінки його фільмів.
- Стабільно високі оцінки перевіряємо: високе середнє (`avgRating`) і малий розкид (`stdDev` — чим менше, тим одностайніші в думці глядачі).

![Запит 4](screenshots/part3_q4.png)

### Запит 5. Рекомендації для користувача 1
```cypher
MATCH (me:User {userId: 1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(other:User)
WHERE r1.rating >= 4 AND r2.rating >= 4
WITH me, other, count(m) AS commonMovies
ORDER BY commonMovies DESC
LIMIT 20
MATCH (other)-[r3:RATED]->(rec:Movie)
WHERE r3.rating >= 4 AND NOT (me)-[:RATED]->(rec)
RETURN rec.title AS recommendation, count(other) AS recommendedBy, round(avg(r3.rating), 2) AS avgRating
ORDER BY recommendedBy DESC, avgRating DESC
LIMIT 10;
```

- Знаходимо 20 користувачів зі схожим смаком, як у користувача 1 (найбільше спільних фільмів, які оцінили на 4–5).
- Беремо фільми, які ці 20 користувачів оцінили на 4–5, а користувач 1 ще НЕ дивився (`NOT (me)-[:RATED]->(rec)`).
- Сортуємо за тим, скільки «схожих» користувачів їх рекомендує.

![Запит 5](screenshots/part3_q5.png)

### Запит 6. Знайти найкоротший ланцюжок зв’язку між двома користувачами через спільні фільми
```cypher
MATCH (u1:User {userId: 1}), (u2:User {userId: 2})
MATCH p = shortestPath((u1)-[:RATED*..6]-(u2))
RETURN [n IN nodes(p) | coalesce(n.title, 'User ' + toString(n.userId))] AS path,
       length(p) AS hops;
```
- `shortestPath` шукає найкоротший шлях по ребрах `RATED` довжиною до 6 кроків.
- Напрямок не вказаний, оскільки шлях іде від користувача до фільму і назад до іншого користувача.
- Список у `RETURN` показує назви фільмів і номери користувачів замість технічних ID.

![Запит 6](screenshots/part3_q6.png)

### Питання

Один крок — це одне ребро `RATED`. Шлях між двома користувачами завжди має парну довжину, бо чергуються користувач → фільм → користувач.

- **Довжина 2:** `User — Movie — User` - користувачі оцінили **один і той самий фільм**.
- **Довжина 4:** `User — Movie — User — Movie — User` - спільних фільмів немає, але є **посередник** - третій користувач, який має спільний фільм з кожним із них.
- **Довжина 6:** двоє посередників. Смаки цих людей дуже різні, і зв'язок між ними слабкий.

---

## Частина 4. Супервузли

Файл `queries/part4_supernodes.cypher`.

**1. Топ-20 вузлів з найбільшою кількістю реберр**
```cypher
MATCH (n)
WITH n, COUNT { (n)--() } AS degree
ORDER BY degree DESC
LIMIT 20
RETURN labels(n)[0] AS label, coalesce(n.title, n.name, 'User ' + toString(n.userId)) AS node, degree;
```
Для кожного вузла рахуємо кількість ребер у будь-якому напрямку і виводимо 20 найбільших.

![Супервузли](screenshots/part4_q1.png)

**2. Середня і максимальна кількість ребер для кожного типу вузлів**
```cypher
MATCH (n)
WITH labels(n)[0] AS label, COUNT { (n)--() } AS degree
RETURN label, count(*) AS nodes, round(avg(degree), 1) AS avgDegree, max(degree) AS maxDegree
ORDER BY maxDegree DESC;
```
Щоб зрозуміти, що аномально, треба знати, що нормально, тому порівнюємо максимум із середнім.

| Тип | Вузлів | Середня кількість ребер | Максимум |
|---|---|---|---|
| Movie | 3 883 | 259 | 3 430 |
| User | 6 040 | 166 | 2 314 |
| Genre | 18 | 356 | 1 603 |

![Статистика](screenshots/part4_q2.png)

**3. Жанри: скільки фільмів у кожному і скільки оцінок проходить через жанр**
```cypher
MATCH (g:Genre)<-[:HAS_GENRE]-(m:Movie)
WITH g, count(m) AS movies, sum(COUNT { (m)<-[:RATED]-() }) AS ratingsThroughGenre
RETURN g.name AS genre, movies, ratingsThroughGenre
ORDER BY movies DESC;
```

| Жанр | Фільмів | Оцінок через жанр |
|---|---|---|
| Drama | 1 603 | 354 529 |
| Comedy | 1 200 | 356 580 |
| Action | 503 | 257 457 |
| Thriller | 492 | 189 680 |

![Жанри](screenshots/part4_q3.png)

### Питання

**1. Які вузли виявилися супервузлами? Скільки у них зв’язків?**

- **Популярні фільми:** *American Beauty* — 3 430 ребер, *Star Wars* IV і V — по 2 995, *Return of the Jedi* — 2 888. Це в 13 разів більше за середній фільм (259). *American Beauty* оцінили 57% усіх користувачів.
- **Найактивніший користувач:** 2 314 оцінок при середньому 166.
- **Жанри:** у *Drama* — 1 603 фільми, у *Comedy* — 1 200. За кількістю ребер вони менші за топ-фільми, але через них «проходить» понад 350 тис. оцінок — третина всієї бази.

**2. Чому запит, що зачіпає такий вузол, працює повільніше, ніж запит по звичайному вузлу з тими самими індексами?**

Індекс допомагає лише **знайти** вузол, але далі Neo4j має пройти по **всіх його ребрах** — і індекс тут не допомагає. Від звичайного фільму — 259 ребер, від *American Beauty* — 3 430. А якщо запит іде далі (фільм → користувачі → їхні фільми), кількість шляхів множиться: 3 428 користувачів × ~166 фільмів кожен ≈ 570 тис. шляхів. Тому один популярний вузол на шляху робить запит у десятки разів важчим.

**3. Яку конкретну стратегію з лекцій ви б застосували для цього датасету? (Підказка: подивіться на жанрові вузли — вони теж супервузли?) Що з ними робити?**

Так, жанри — супервузли, їх лише 18, а через них проходять сотні тисяч оцінок (запит 4 через жанри мусить обійти мільйон ребер `RATED`).

Для цього датасету я б застосувала наступну стратегію:

**Стратегія 3 — денормалізація.** Більшість наших запитів через жанри потребують лише готових чисел - середньої оцінки і кількості оцінок, тому їх можна порахувати **один раз** після завантаження і зберегти як властивості вузлів:

```cypher
// середня оцінка і кількість оцінок для кожного фільму
MATCH (m:Movie)<-[r:RATED]-()
WITH m, avg(r.rating) AS avgRating, count(r) AS numRatings
SET m.avgRating = avgRating, m.numRatings = numRatings;
```

Тоді запит 1 стане простим фільтром `WHERE m.avgRating > 4.0`, а запит 4 обходитиме 3 883 фільми замість мільйона оцінок (також можна зберегти готову статистику прямо у вузлах `Genre`).

Недолік: числа треба оновлювати при кожній новій оцінці, інакше вони застаріють.

---

## Аналіз і висновки

**1. Граф vs SQL**

У SQL дані зберігалися б у трьох таблицях: `users`, `movies`, `ratings`; запити 1, 2, 4 у SQL пишуться легко — звичайні `JOIN` і `GROUP BY`. Складнощі починаються з запитів, де треба проходити по зв'язках кілька кроків.

Запит 5 (рекомендації) у SQL можливий, але потребує трьох з'єднань таблиці `ratings` самої з собою:

```sql
WITH similar AS (
  SELECT r2.user_id, COUNT(*) AS common
  FROM ratings r1
  JOIN ratings r2 ON r1.movie_id = r2.movie_id AND r2.user_id <> r1.user_id
  WHERE r1.user_id = 1 AND r1.rating >= 4 AND r2.rating >= 4
  GROUP BY r2.user_id
  ORDER BY common DESC
  LIMIT 20
)
SELECT m.title, COUNT(*) AS recommended_by
FROM similar s
JOIN ratings r3 ON r3.user_id = s.user_id AND r3.rating >= 4
JOIN movies m ON m.movie_id = r3.movie_id
WHERE NOT EXISTS (SELECT 1 FROM ratings r WHERE r.user_id = 1 AND r.movie_id = r3.movie_id)
GROUP BY m.title
ORDER BY recommended_by DESC
LIMIT 10;
```

Це вдвічі довше і складніше читати, ніж у Cypher.

Запит 6 (найкоротший шлях) у SQL написати, мабуть, **найважче**. Функції «найкоротший шлях» немає, тому у SQL потрібен рекурсивний запит (`WITH RECURSIVE`), який на кожному кроці з'єднує таблицю з 1 млн рядків саму з собою (на глибині 4–6 кількість проміжних рядків збільшується до мільярдів). У Neo4j це одна функція `shortestPath`, яка просто ходить по ребрах від вузла до вузла.

**2. Де граф програє?**

Граф програє, коли треба обробити **всі дані одразу**, а не пройтися по зв'язках від конкретного вузла:
- **Агрегації по всій базі:** avg оцінка по роках, кількість оцінок за місяць, розподіл за віком тощо. Реляційна база робить це швидше, бо читає дані підряд, а графу треба обійти кожне ребро окремо.
- **Звіти і BI:** Power BI, Excel та інші інструменти звітності працюють з таблицями, а не з графами.

**3. Покращення схеми**

- **Запити 1 і 4 — зберігати готову статистику у вузлах:** після завантаження один раз порахувати й записати `m.avgRating` і `m.numRatings` у кожен фільм. Тоді запит 1 стане простим фільтром `WHERE m.avgRating > 4.0` без обходу тисяч оцінок, а запит 4 агрегуватиме 3 883 фільми замість 1 млн оцінок; обрана вище **Стратегія 3 — денормалізація**.
- **Запит 5 — заздалегідь створені ребра схожості:** один раз порахувати схожість користувачів і зберегти її як ребро `(User)-[:SIMILAR {weight}]->(User)`. Тоді рекомендація — буде виглядати як короткий шлях `me → SIMILAR → other → RATED → фільм`, без важкого пошуку схожих користувачів при кожному запиті.
