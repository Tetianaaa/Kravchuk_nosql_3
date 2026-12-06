// Частина 4 — Виявлення супервузлів
// queries/part4_supernodes.cypher

// 1. Топ-20 вузлів з найбільшою кількістю ребер
MATCH (n)
WITH n, COUNT { (n)--() } AS degree
ORDER BY degree DESC
LIMIT 20
RETURN labels(n)[0] AS label,
       coalesce(n.title, n.name, 'User ' + toString(n.userId)) AS node,
       degree;


// 2. Середня і максимальна кількість ребер для кожного типу вузлів, щоб зрозуміти, що для кожного типу нормально, а що аномально
MATCH (n)
WITH labels(n)[0] AS label, COUNT { (n)--() } AS degree
RETURN label,
       count(*) AS nodes,
       round(avg(degree), 1) AS avgDegree,
       max(degree) AS maxDegree
ORDER BY maxDegree DESC;


// 3. Жанри: скільки фільмів у кожному і скільки оцінок проходить через жанр
MATCH (g:Genre)<-[:HAS_GENRE]-(m:Movie)
WITH g, count(m) AS movies, sum(COUNT { (m)<-[:RATED]-() }) AS ratingsThroughGenre
RETURN g.name AS genre, movies, ratingsThroughGenre
ORDER BY movies DESC;
