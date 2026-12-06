// Частина 3 — Запити різної складності
// queries/part3.cypher

// Запит 1. Знайти всі фільми жанру «Thriller» із середнім рейтингом вище 4.0
// (додао умову по фільмам з 20+ оцінками, щоб відсіяти фільми з 1–2 оцінками)
MATCH (:Genre {name: 'Thriller'})<-[:HAS_GENRE]-(m:Movie)<-[r:RATED]-(:User)
WITH m, avg(r.rating) AS avgRating, count(r) AS numRatings
WHERE avgRating > 4.0 AND numRatings >= 20
RETURN m.title AS title, m.year AS year, round(avgRating, 2) AS avgRating, numRatings
ORDER BY avgRating DESC;


// Запит 2. Знайти користувачів, які поставили оцінку 5 більш ніж 50 фільмам
MATCH (u:User)-[r:RATED]->(:Movie)
WHERE r.rating = 5
WITH u, count(r) AS fives
WHERE fives > 50
RETURN u.userId AS userId, u.gender AS gender, u.age AS age, fives
ORDER BY fives DESC;


// Запит 3. Знайти фільми, які обидва користувачі (наприклад, userId=1 і userId=2) оцінили високо (рейтинг ≥ 4)
MATCH (u1:User {userId: 1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User {userId: 2})
WHERE r1.rating >= 4 AND r2.rating >= 4
RETURN m.title AS title, r1.rating AS user1Rating, r2.rating AS user2Rating
ORDER BY title;


// Запит 4. Знайти жанри, чиї фільми стабільно отримують високі оцінки — середній рейтинг і кількість оцінок
MATCH (g:Genre)<-[:HAS_GENRE]-(:Movie)<-[r:RATED]-(:User)
RETURN g.name AS genre,
       round(avg(r.rating), 2) AS avgRating,
       count(r) AS numRatings,
       round(stDev(r.rating), 2) AS stdDev
ORDER BY avgRating DESC;


// Запит 5. Рекомендації для користувача 1:
// 1 - знаходимо 20 користувачів з найбільшою кількістю спільних фільмів, оцінених на 4–5
// 2 - беремо фільми, які вони оцінили на 4–5, а користувач 1 ще не дивився
MATCH (me:User {userId: 1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(other:User)
WHERE r1.rating >= 4 AND r2.rating >= 4
WITH me, other, count(m) AS commonMovies
ORDER BY commonMovies DESC
LIMIT 20
MATCH (other)-[r3:RATED]->(rec:Movie)
WHERE r3.rating >= 4 AND NOT (me)-[:RATED]->(rec)
RETURN rec.title AS recommendation,
       count(other) AS recommendedBy,
       round(avg(r3.rating), 2) AS avgRating
ORDER BY recommendedBy DESC, avgRating DESC
LIMIT 10;


// Запит 6. Знайти найкоротший ланцюжок зв’язку між двома користувачами через спільні фільми
MATCH (u1:User {userId: 1}), (u2:User {userId: 2})
MATCH p = shortestPath((u1)-[:RATED*..6]-(u2))
RETURN [n IN nodes(p) | coalesce(n.title, 'User ' + toString(n.userId))] AS path,
       length(p) AS hops;
