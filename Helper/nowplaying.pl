# Loads the Now Playing library into Apple's perl. Usage: perl nowplaying.pl <library>
use strict;
use warnings;
use DynaLoader;

my $library = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
my $symbol = DynaLoader::dl_find_symbol($library, "ledge_run") or die DynaLoader::dl_error();
DynaLoader::dl_install_xsub("main::ledge_run", $symbol);
ledge_run();
