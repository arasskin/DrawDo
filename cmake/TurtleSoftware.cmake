# Shared source dependency, checked out next to DrawDo by default.
get_filename_component(_turtle_default "${CMAKE_CURRENT_LIST_DIR}/../../turtle_software" ABSOLUTE)
set(TURTLE_SOFTWARE_ROOT "${_turtle_default}" CACHE PATH "Turtle Software checkout")
if(NOT EXISTS "${TURTLE_SOFTWARE_ROOT}/datafriend/CMakeLists.txt")
  message(FATAL_ERROR "Turtle Software not found at ${TURTLE_SOFTWARE_ROOT}. Clone https://github.com/arasskin/turtle_software next to DrawDo, or set -DTURTLE_SOFTWARE_ROOT=/path/to/turtle_software.")
endif()
unset(_turtle_default)
