# Resiliencia DNS frente a ataques "Water Torture" / NXDOMAIN Flooding

> Documento educativo sobre el funcionamiento conceptual de los ataques de tipo *Water Torture* (también conocidos como *Random Subdomain Attack* o *NXDOMAIN Flooding*) contra la infraestructura DNS autoritativa, y las técnicas de mitigación y defensa asociadas.
>
> Este documento **no** describe el uso de herramientas ofensivas ni proporciona instrucciones operativas para lanzar ataques. Su propósito es servir de referencia para equipos de administración de sistemas, SRE y seguridad defensiva que necesiten entender el vector de ataque para poder diseñar y validar defensas.

---

## Índice

1. [¿Qué es un ataque Water Torture?](#qué-es-un-ataque-water-torture)
2. [Por qué es efectivo contra el DNS](#por-qué-es-efectivo-contra-el-dns)
3. [Arquitectura DNS y puntos de fallo](#arquitectura-dns-y-puntos-de-fallo)
4. [Variantes conocidas](#variantes-conocidas)
5. [Cómo detectarlo](#cómo-detectarlo)
6. [Técnicas de mitigación](#técnicas-de-mitigación)
7. [Buenas prácticas para pruebas de resiliencia en laboratorio](#buenas-prácticas-para-pruebas-de-resiliencia-en-laboratorio)
8. [Referencias](#referencias)

---

## ¿Qué es un ataque Water Torture?

Un ataque **Water Torture** (o *Random Subdomain Attack*) es una forma de denegación de servicio (DoS/DDoS) dirigida contra el **servidor DNS autoritativo** de un dominio. En lugar de saturar directamente el ancho de banda del objetivo, el atacante genera un volumen masivo de consultas a subdominios **aleatorios e inexistentes** dentro de un dominio legítimo (por ejemplo, `x7fk29.midominio.com`, `a91jd3.midominio.com`, etc.).

La idea central es explotar una asimetría de coste:

- Generar una consulta aleatoria es prácticamente gratis para el atacante.
- Resolver esa consulta obliga al servidor autoritativo (y a menudo a resolutores recursivos intermedios) a realizar trabajo real: búsquedas en zona, generación de respuestas NXDOMAIN, y en muchos casos consultas en cascada hacia servidores upstream.

Al no existir esos subdominios, cada consulta termina en una respuesta `NXDOMAIN`, pero el coste de procesamiento ya se ha pagado.

## Por qué es efectivo contra el DNS

| Factor | Descripción |
|---|---|
| **Amplificación por reflexión recursiva** | Si las consultas se envían a través de resolutores recursivos abiertos, estos reenvían la consulta al servidor autoritativo, multiplicando el origen del tráfico y dificultando el filtrado por IP de origen. |
| **Caché ineficaz** | Los sistemas de caché DNS están optimizados para nombres repetidos y populares. Como cada subdominio es único y aleatorio, la caché no puede absorber la carga: cada consulta llega "fresca" al autoritativo. |
| **Coste asimétrico** | Generar una consulta es trivial; resolverla y construir una respuesta NXDOMAIN firmada (en zonas con DNSSEC) consume CPU y recursos de forma desproporcionada. |
| **Dificultad de filtrado** | Al no existir un patrón de nombre reconocible ni una IP de origen única (especialmente con múltiples resolutores o spoofing), el tráfico malicioso se mezcla con el legítimo. |
| **Efecto colateral en resolutores** | Además del autoritativo objetivo, los resolutores recursivos intermedios (ISPs, DNS públicos) también sufren carga adicional, lo que puede convertir el ataque en un problema de terceros. |

## Arquitectura DNS y puntos de fallo

Para entender dónde impacta este ataque, conviene repasar la cadena de resolución:

```
Cliente → Resolutor recursivo (ISP / público) → Servidor raíz (.)
        → Servidor TLD (.com, .es...) → Servidor autoritativo del dominio
```

Un ataque Water Torture típicamente se dirige al **último eslabón**: el servidor autoritativo del dominio objetivo. Pero si el volumen es suficientemente alto y no se filtra bien, puede degradar también:

- Los **resolutores recursivos** intermedios (consumo de memoria de caché, CPU).
- En casos extremos y a mayor escala, incluso servidores **TLD** o de **zona raíz**, como ocurrió con la variante NXNSAttack (ver más abajo), que explota el mecanismo de delegación NS para amplificar el efecto.

## Variantes conocidas

| Variante | Mecanismo | Impacto adicional |
|---|---|---|
| **Random Subdomain Attack (clásico)** | Consultas a subdominios aleatorios inexistentes bajo un dominio válido | Sobrecarga directa del autoritativo y de la caché de resolutores |
| **NXNSAttack (2020, CVE-2020-8616 y relacionados)** | Explota la resolución de delegaciones NS: una única consulta puede generar múltiples consultas adicionales del resolutor hacia servidores NS falsos o inexistentes | Factor de amplificación mucho mayor (se documentaron ratios de amplificación de decenas de veces) |
| **Phantom Domain Attack** | El resolutor consulta dominios que responden muy lentamente o no responden, agotando los *sockets* y colas de espera del resolutor | Afecta más a la disponibilidad del resolutor que a la del autoritativo |
| **DNSSEC Amplification asociado** | Cuando la zona usa DNSSEC, las respuestas NXDOMAIN firmadas (NSEC/NSEC3) son más grandes y costosas de generar, aumentando el coste por consulta | Mayor consumo de CPU y de ancho de banda de salida |

## Cómo detectarlo

Señales típicas en los logs y métricas del servidor DNS autoritativo:

- Incremento súbito y sostenido de la tasa de consultas (QPS) sin relación con tráfico legítimo esperado.
- Proporción anormalmente alta de respuestas `NXDOMAIN` frente al total de respuestas.
- Los nombres consultados no siguen ningún patrón reconocible (aleatoriedad alta, entropía elevada en las etiquetas de subdominio).
- Consultas provenientes de un número elevado y disperso de IPs de resolutores, en lugar de clientes finales reconocibles.
- Aumento de latencia en la resolución de nombres legítimos del mismo dominio como efecto colateral.

Herramientas útiles para monitorización: `dnstop`, `dnscap`, métricas nativas de BIND (`rndc stats`), Unbound (`unbound-control stats`), o soluciones de observabilidad DNS específicas (p. ej. Farsight/DNSDB, Akamai/Cloudflare DNS analytics si el dominio está detrás de un proveedor gestionado).

## Técnicas de mitigación

| Técnica | Qué hace | Dónde se aplica |
|---|---|---|
| **Response Rate Limiting (RRL)** | Limita la tasa de respuestas idénticas o similares (mismo tipo de respuesta, mismo prefijo de red origen) por unidad de tiempo | Servidor autoritativo (BIND9 `rate-limit`, Knot DNS, PowerDNS) |
| **Negative caching agresivo** | Aumenta el TTL de las respuestas NXDOMAIN cacheadas para reducir consultas repetidas al autoritativo | Resolutores recursivos (RFC 2308 / RFC 8198 "aggressive NSEC caching" con DNSSEC) |
| **Anycast + escalado horizontal** | Distribuye la carga entre múltiples nodos geográficamente dispersos, absorbiendo picos de tráfico | Infraestructura de red del proveedor DNS |
| **Filtrado y listas de reputación** | Bloqueo o *rate-limiting* de resolutores abiertos conocidos por ser abusados, o de rangos IP con comportamiento anómalo | Firewall / DNS firewall / ACLs en el servidor autoritativo |
| **DNS Cookies (RFC 7873)** | Mecanismo ligero de verificación que dificulta el *spoofing* de IP de origen en consultas UDP | Servidor autoritativo y resolutor (soporte en BIND9, Knot, Unbound recientes) |
| **Separar autoritativo de recursivo** | Nunca ejecutar un servidor que sea autoritativo y recursivo abierto a la vez, evitando efectos de amplificación cruzada | Diseño de arquitectura |
| **Servicios DNS gestionados con protección DDoS** | Proveedores como Cloudflare, AWS Route 53, NS1, Akamai incluyen mitigación de este vector por diseño (escala + filtrado + anycast) | Externalización de la zona autoritativa |
| **Límite de consultas NS por respuesta (mitigación NXNSAttack)** | Los resolutores modernos limitan cuántos servidores NS de una delegación intentan resolver antes de desistir | Configuración del resolutor recursivo |
| **Auditoría de zona y delegaciones** | Revisar periódicamente que las delegaciones NS del propio dominio no apunten a servidores inexistentes o mal configurados, que podrían ser usados para amplificación indirecta | Gestión de la zona DNS |

## Buenas prácticas para pruebas de resiliencia en laboratorio

Si el objetivo es **validar** que la infraestructura DNS propia resiste este tipo de patrón de tráfico, algunas recomendaciones generales de metodología (sin entrar en herramientas concretas):

1. **Aislamiento total**: las pruebas deben ejecutarse contra infraestructura propia, en un entorno de laboratorio segmentado de la red de producción y de Internet, nunca contra dominios o servidores de terceros.
2. **Autorización explícita y documentada**: aunque sea infraestructura propia, es buena práctica dejar constancia por escrito (ventana de mantenimiento, aprobación del equipo responsable) antes de generar tráfico de estrés.
3. **Línea base (*baseline*) previa**: capturar métricas de QPS, latencia y uso de recursos en condiciones normales para poder comparar el impacto real de la prueba.
4. **Incremento gradual de carga**: escalar el volumen de consultas progresivamente en lugar de saturar de golpe, para poder identificar el punto exacto de degradación.
5. **Monitorización simultánea**: observar en tiempo real CPU, memoria, tasa de NXDOMAIN y latencia del servidor bajo prueba, así como el estado de los resolutores recursivos intermedios si están dentro del alcance del laboratorio.
6. **Plan de rollback**: tener preparado el mecanismo para detener la prueba inmediatamente si se observan efectos no previstos (por ejemplo, impacto en servicios que dependen del mismo resolutor).
7. **Documentación de resultados**: registrar en qué punto se activan las mitigaciones (RRL, etc.), su efectividad, y cualquier falso positivo generado sobre tráfico legítimo simulado.

## Referencias

- RFC 2308 — *Negative Caching of DNS Queries*
- RFC 7873 — *Domain Name System (DNS) Cookies*
- RFC 8198 — *Aggressive Use of DNSSEC-Validated Cache*
- Afek, Y. et al. (2020) — *NXNSAttack: Recursive DNS Inefficiencies and Vulnerabilities*
- Documentación oficial de BIND9 sobre *Response Rate Limiting*
- Documentación de Knot DNS y PowerDNS sobre mitigación de amplificación

---

*Este documento tiene fines exclusivamente educativos y de referencia para la defensa de infraestructura DNS. No sustituye el asesoramiento de un profesional de seguridad ni las recomendaciones específicas del proveedor de tu infraestructura DNS.*
