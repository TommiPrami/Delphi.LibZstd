// Compiler settings of all units of this library. Delphi needs none.

{$IFDEF FPC}
  {$MODE DELPHI}
  {$WARN 5028 OFF} // unused constants: the units of the C libraries have all of them
  {$IF FPC_FULLVERSION >= 30301} // anonymous functions
    {$MODESWITCH FUNCTIONREFERENCES}
    {$MODESWITCH ANONYMOUSFUNCTIONS}
    {$DEFINE HAS_FUNCTION_REFERENCES}
  {$ELSE}
    {$DEFINE HAS_CONSTREF_COMPARER} // functions for TComparer.Construct have constref parameters
  {$ENDIF}
{$ENDIF}
