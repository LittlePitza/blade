# Mantenimiento térmico — Razer Blade 14 2021 (RZ09-0370)

Investigación del 21-nov-2026. Los precios son de Amazon México ese día y son aproximados.
Lo que no pudo confirmarse en una fuente va marcado como **sin confirmar**.

## 1. Lo que midió el equipo hoy

| Lectura (equipo enchufado, casi en reposo) | Valor |
|---|---|
| GPU RTX 3070 | 65–68 °C consumiendo solo ~30 W, 7 % de carga |
| Ventiladores (tacómetro) | 5 100–5 400 rpm, es decir, al máximo |
| CPU | 5–25 % de carga; **temperatura no legible sin permisos de administrador** |

Referencias para este mismo modelo cuando era nuevo:

| Escenario | CPU | GPU | Fuente |
|---|---|---|---|
| Reposo | 52 °C | 41 °C | Notebookcheck [2] |
| The Witcher 3 | 83 °C | 71 °C | Notebookcheck [2] |
| Metro Exodus (promedio) | 77 °C | 76 °C | Tom's Hardware [1] |
| Juego en modo CPU Boost | 95 °C, picos de 99 °C | ~70 °C | Ultrabookreview [36] |

Lectura: una GPU a 68 °C con 30 W y los ventiladores a tope está casi a la temperatura que
de nueva alcanzaba jugando (71–76 °C con unos 100 W). Apunta a polvo en las aletas o a pasta
degradada. Matiz: la GPU no estaba dormida porque el modo «Máximo rendimiento» de NVIDIA la
mantiene a frecuencia alta; aun así, 30 W no justifican esa temperatura con los ventiladores
al máximo.

Falta la temperatura de la CPU, que es el dato decisivo. Para verla: abre HWiNFO64 (ya está
instalado) en modo «Sensors only» y mira «CPU (Tctl/Tdie)». Límites: CPU 105 °C [34], GPU
87 °C [33]. Señales de repaste (regla práctica, sin confirmar): reposo por encima de
65–70 °C, CPU clavada en 95–100 °C con caídas de frecuencia fuera del modo Boost, GPU en
85–87 °C, o más de 10–15 °C de diferencia entre núcleos.

**Limpia primero**: el polvo por sí solo puede sumar hasta 20 °C [33].

## 2. Qué comprar

| Artículo | Para qué | Precio aprox. |
|---|---|---|
| Destornillador **Torx T5** de calidad (Wiha 26705) | Los 10 tornillos de la tapa; la punta exacta es lo que evita barrerlos | $285 [37c] |
| Puntas **Phillips #0 y #1** (iFixit Moray) | Tornillos internos: batería, ventiladores, cámara de vapor | $570 [37d] |
| Spudger y púas de plástico | Tapa, conectores, despegar la cámara de vapor | — |
| Alcohol isopropílico 99 % + paños sin pelusa | Quitar la pasta vieja | $90 [37e] |
| Brocha suave + soplador eléctrico (o aire en lata) | Polvo de ventiladores y aletas | $429 [37f] |
| Interfaz térmica (ver apartado 3) | — | $342–399 |
| Tornillos de repuesto **T5 M2×3.5** (12 piezas) | Sustituir el barrido y los que se dañen | $189 [37j] |
| Extractor de precisión (Anex 3610-N, M1–M2.6) | El tornillo barrido | $500 [37h] |
| Epóxico J-B KwikWeld, cinta de enmascarar, lentes | El tornillo barrido | $157 [37k] |
| Tapete magnético, pulsera antiestática | Orden de tornillos y descargas | — |

Al soplar, **sujeta las aspas**: el giro libre genera voltaje y daña el rodamiento [32].

## 3. Pasta térmica

En un portátil con el chip al aire, lo que mata a la pasta es el *pump-out*: los ciclos de
calor la expulsan de entre el chip y el disipador.

| Opción | Dato | Veredicto |
|---|---|---|
| **Honeywell PTM7950** (lámina de cambio de fase, 0,2–0,25 mm) | 8,5 W/mK, sin *pump-out* [14] | **Primera opción** |
| **Arctic MX-6** | Arctic la recomienda para chip directo y afirma que resiste el *pump-out* [19] | **Segunda, fácil de conseguir** ($399, 4 g [37g]) |
| Thermal Grizzly Kryonaut | El propio fabricante admite que es propensa al *pump-out* en chip directo [18] | No |
| Metal líquido | Conductor, incompatible con aluminio, mancha el cobre [20] | No |

- **PTM7950**: Honeywell no vende al menudeo, así que hay falsificaciones. Lo trazable en
  Amazon México es la **Thermal Grizzly PhaseSheet PTM 50×40 mm** ($342 [37a]): misma clase
  de material, no es PTM7950. Los «PTM7950» genéricos ($190–770 [37b]) son de autenticidad
  incierta. Vendedores con reputación: LTT Store [22], MODDIY [21].
- **Aplicación**: enfriar la lámina en el refrigerador, cortarla al tamaño del chip con los
  films puestos, presionar, retirar los films y bajar el disipador recto, sin deslizar [15][16].
- **Asentado**: unos 10 ciclos de calentar por encima de 60 °C y enfriar. No compares
  temperaturas el primer día [16][17].
- De fábrica trae pasta de silicona convencional, sin metal líquido [2].
- **Pads térmicos**: nadie ha documentado sus grosores para este modelo (sin confirmar).
  Conserva los originales en su sitio y no los cambies salvo que se rompan.

## 4. Desarmado

No hay guía oficial ni de iFixit para el RZ09-0370. Lo documentado es el Blade 14 2022, que
comparte batería y disposición [4][5].

1. **Tapa inferior**: 10 tornillos Torx T5 [1][2][3]. Con todos fuera sale fácil; palanca
   suave con púa de plástico [3]. Medida M2×3.5 según la comunidad (sin confirmar) [28].
2. **Batería**: 2 tornillos Phillips #0 en el conector y desconectar. Siempre lo primero [4][5].
3. **Ventiladores**: cable y 4 Phillips [4].
4. **Cámara de vapor**: 7 Phillips; moverla un poco y levantar [4]. Afloja en cruz y poco a
   poco. El orden exacto no está documentado (sin confirmar).
5. En el 2022 se retira antes la placa (11 tornillos) [4]. Si en el 2021 la cámara sale sin
   quitarla: sin confirmar.

Precauciones: los tornillos son blandos y se barren al reapretar, así que aprieta suave
[28][29]. Un dueño de este modelo perdió la carga de batería tras un desarme completo [10]:
comprueba el conector de batería antes de cerrar.

Vídeos: Blade 14 2022 [11]; «Blade 14 2021 After Repaste» [12] (contenido sin verificar).

## 5. El tornillo barrido

Suponiendo que es uno de los T5 avellanados de la tapa. **Saca primero los otros nueve** y
cubre con cinta alrededor y sobre las rejillas. De menos a más destructivo:

1. **Punta T5 nueva y mucha presión vertical**, girando lento. Si no agarra, para: insistir
   lo empeora [23][26].
2. **Liga ancha o látex** entre punta y tornillo [23]. Falló en Razer y en Framework [24][29].
3. **Gotas de fricción** (Bondhus Screw Grab) [40].
4. **Torx T6 asentado a presión** [24] o un plano de 1,3 mm [26]. Sin martillo: flexa la tapa.
5. **Calor**: punta de cautín sobre la cabeza para ablandar el fijador de rosca [23].
   Poco tiempo y lejos de la batería. Que Razer use fijador no está confirmado oficialmente.
6. **Pegar la punta**: epóxico J-B Weld en una punta T5 sacrificable, curar 24 h y girar
   despacio. Fue lo que resolvió un caso idéntico en Framework [24]. El pegamento
   instantáneo falló en Razer [29].
7. **Extractor micro** a mano y con presión. Puede no agarrar si hay fijador [27].
8. **Ranura con minitorno** y disco fino [23]. Como la cabeza está al ras, marcarás la tapa.
9. **Taladrar la cabeza**: broca de 1,5–2 mm con tope de cinta a ~1 mm, solo hasta que la
   cabeza se suelte. Luego quitas la tapa y sacas el vástago con pinzas. Un dueño de Blade
   tuvo que llegar a esto [28]. Recoge la rebaba con imán y aire: provoca cortos [23][24].

Recomendación: 1 → 4 → 6. El epóxico es lento pero no daña nada; deja 7–9 como último recurso.

Si el barrido es un Phillips **interno**, la cabeza sobresale y sirven unas pinzas
extractoras. Con la batería desconectada y sin minitorno cerca de la placa.

Después: tornillo nuevo T5 M2×3–3.5. Un M2×4 queda salido [28].

## Fuentes

1. https://www.tomshardware.com/reviews/razer-blade-14-review
2. https://www.notebookcheck.net/Razer-Blade-14-Ryzen-9-Laptop-Review-Blade-Pro-17-Performance-At-Half-The-Size.546754.0.html
3. https://laptopmedia.com/highlights/how-to-open-razer-blade-14-early-2022-disassembly-and-upgrade-options/
4. https://www.ifixit.com/Teardown/Razer+Blade+14+2022+Teardown/239413
5. https://www.ifixit.com/Guide/Razer+Blade+14+2022+Battery+Replacement/239596
10. https://insider.razer.com/razer-support-45/blade-14-2023-battery-detected-but-work-only-with-charger-worked-well-before-issue-after-unmount-remount-77063
11. https://www.youtube.com/watch?v=TL4j3Z3Xx_Q
12. https://www.youtube.com/watch?v=y-9aFfEhdPA
14. https://www.solstice.com/us/en/products/advanced-semiconductor-materials/thermal-management/phase-change-materials/ptm7950
15. https://community.frame.work/t/honeywell-ptm7950-phase-change-thermal-pads-sheets-application-tips-and-results/20245
16. https://www.thermal-grizzly.com/en/phasesheet-ptm/s-tg-ps-50-40
17. https://www.igorslab.de/en/mythos-phase-change-and-burn-in-example-measurement-with-the-honeywell-ptm7950/1/
18. https://www.thermal-grizzly.com/en/kryonaut/s-tg-k-001-rs
19. https://www.arctic.de/en/MX-6/ACTCP00080A
20. https://www.thermal-grizzly.com/en/conductonaut/s-tg-c-001-r
21. https://help.moddiy.com/en/article/questions-about-honeywell-packaging-w1uxve
22. https://www.lttstore.com/products/ptm7950-phase-change-thermal-pad
23. https://www.ifixit.com/Guide/How+to+Remove+a+Stripped+Screw/13213
24. https://community.frame.work/t/solved-bottom-cover-stripped-screw-removal-options/77718
26. https://www.ifixit.com/Answers/View/181656/Stripped+heatsink+T5+screw!+What+to+do
27. https://www.ifixit.com/products/precision-screw-extractor-set
28. https://insider.razer.com/systems-14/razer-blade-2020-screws-17859
29. https://insider.razer.com/razer-support-45/razer-blade-pro-17-2020-stripped-torx-screws-22497
32. https://www.ifixit.com/Wiki/Computer_System_Cleaning
33. https://laptopwiki.eu/laptopwiki/guides/general/thermalguide
34. https://www.notebookcheck.net/AMD-Ryzen-9-5900HX-Processor-Benchmarks-and-Specs.512761.0.html
36. https://www.ultrabookreview.com/47819-razer-blade-14-review/
37. Amazon México: a https://www.amazon.com.mx/dp/B0DB84CQW6 · b https://www.amazon.com.mx/s?k=PTM7950 · c https://www.amazon.com.mx/dp/B000T9XTWS · d https://www.amazon.com.mx/dp/B08NWKMT8V · e https://www.amazon.com.mx/dp/B0DLS3H7FY · f https://www.amazon.com.mx/dp/B0BW45F7S2 · g https://www.amazon.com.mx/dp/B09VDL3CW6 · h https://www.amazon.com.mx/dp/B08W1RXZB9 · j https://www.amazon.com.mx/dp/B0F83HB1H3 · k https://www.amazon.com.mx/dp/B0006O1ICY
40. https://www.microcenter.com/product/616522/Screw_Grab_Friction_Drops
