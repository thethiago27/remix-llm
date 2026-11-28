#include "ponte/tipos.hpp"

extern "C" const char *rm_texto_utf8(const RMTexto *texto) noexcept { return texto ? texto->texto.c_str() : ""; }
extern "C" void rm_texto_destruir(RMTexto *texto) noexcept { delete texto; }
