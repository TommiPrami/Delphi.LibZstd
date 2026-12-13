# Delphi.LibZstd

Builds on wor done by Denis Anisimov: https://github.com/DenisAnisimov/ZSTD.pas. Original repository does not have any license, slapped on permissive MIT license. Because many people does not want to use code trhat has no explisit license. If that is problem with original author, will change for sure if it is permissive enough, if not will remove repository and start over from scratch.

TODO:
  - To kee this work properly with Delphi 13+ (trying to keep compatibility for D11+ or more, pull reguests are welcome but not for oldest Delphi versions, lets say need to have full unicode support at least, and most likely PPL support.)
  - Support for wider feature set of the library
  - Support for multi file archives
    - if supported bty the API and standard, different compression settings by file/file type(s)
  - building scripts for C/C++ sourses to dll
    - Win32
    - Win64
    - Win64Arm
  - Lazarus support for (Lower priority)
    - Win32
    - Wi64
    - Linux
    - MacOS
  
