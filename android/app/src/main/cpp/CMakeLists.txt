cmake_minimum_required(VERSION 3.18)
project(rensi_mpv C)

# Guarda nativa del plano de vídeo. No enlaza con libmpv: la resuelve en
# ejecución (la biblioteca la aporta media_kit_libs_android_video).
add_library(rensi_mpv SHARED rensi_mpv.c)
target_compile_options(rensi_mpv PRIVATE -Wall -Wextra -Werror -O2 -fvisibility=hidden)
target_link_libraries(rensi_mpv dl)
# Páginas de 16 KB (exigido por Android 15+ en 64 bits).
target_link_options(rensi_mpv PRIVATE -Wl,-z,max-page-size=16384)

# Clave de las copias con contraseña. La abre Dart (`backup_kdf.dart`).
add_library(rensi_kdf SHARED rensi_kdf.c)
target_compile_options(rensi_kdf PRIVATE -Wall -Wextra -Werror -O3 -fvisibility=hidden)
target_link_options(rensi_kdf PRIVATE -Wl,-z,max-page-size=16384)

# Pérdida de letras provocada: solo en la app QA (build.gradle.kts).
if(RENSI_QA)
  add_library(rensi_qa_glyphs SHARED rensi_qa_glyphs.c)
  target_compile_options(rensi_qa_glyphs PRIVATE -Wall -Wextra -Werror -O2 -fvisibility=hidden)
  target_link_libraries(rensi_qa_glyphs dl log)
  target_link_options(rensi_qa_glyphs PRIVATE -Wl,-z,max-page-size=16384)
endif()
