# Verify ELF magic and e_machine (little-endian uint16 at offset 18) match the Flutter target arch.
file(READ "${KEEVA_FACADE_SO}" _ELF_MAGIC OFFSET 0 LIMIT 4 HEX)
if(NOT "${_ELF_MAGIC}" STREQUAL "7f454c46")
  message(FATAL_ERROR "libkeeva_facade.so is not a valid ELF file at ${KEEVA_FACADE_SO}: magic=${_ELF_MAGIC}")
endif()
file(READ "${KEEVA_FACADE_SO}" _ELF_MACHINE OFFSET 18 LIMIT 2 HEX)
if(NOT "${_ELF_MACHINE}" STREQUAL "${_KEEVA_EXPECTED_ELF_MACHINE}")
  message(FATAL_ERROR "libkeeva_facade.so architecture mismatch at ${KEEVA_FACADE_SO}: ELF e_machine=${_ELF_MACHINE}, expected=${_KEEVA_EXPECTED_ELF_MACHINE} for ${FLUTTER_TARGET_PLATFORM}")
endif()
