# Evidências: loudness e dinâmica

O que as normas definem e o que os estudos mediram. Cada linha diz o nível e a fonte em `FONTES.md`.

- A loudness ponderada K do BS.1770 correlaciona r = 0,977 com a loudness percebida nos três conjuntos de dados da norma; o true peak usa sobreamostragem de 4× [formalizado · direta · F79]
- O R 128 normaliza programas de radiodifusão a −23 LUFS com true peak até −1 dBTP; o alvo de −23 LUFS não vale para um master de pista [formalizado · a validar · F80]
- O Momentary usa janela de 0,4 s e o Short-term de 3 s, os dois sem gate; o medidor ao vivo atualiza a pelo menos 10 Hz [formalizado · direta · F81]
- O LRA é a distância entre os percentis 10 e 95 do Short-term com gate; programas muito curtos, com silêncio na borda, ou feitos de falas isoladas, podem dar LRA enganosamente alto. A norma não fixa duração mínima [formalizado · direta · F82]
- Nos álbuns das paradas da Billboard 200, a faixa dinâmica e as vendas têm r² = 0,0000356 [validado · a validar · F56]
- A resposta da pele no drop acompanhou o fluxo espectral e não a energia global (RMS); a excitação acompanhou o fluxo espectral, o brilho e a rugosidade [validado · a validar · F36, F37]
- Nas faixas de pista anotadas, o drop tem a maior energia por banda, o breakdown pouca, e a energia sobe da intro ao build e ao drop [validado · a validar · F14]
- Nos planos de 27/11, o limiter do primeiro drop medido reduziu 2,8 e 1,9 dB no p95, com pico de entrada de +6,4 e +3,2 dBFS [heurística · F101]
