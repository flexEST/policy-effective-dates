use strict;
use warnings;
use Test::More;
use File::Temp qw(tempfile);
use FindBin;
use IPC::Open3;
use Symbol qw(gensym);
use JSON::PP;

my $program = "$FindBin::Bin/../audit.pl";
my $example = "$FindBin::Bin/../examples/policies.json";
sub run {
    my $err = gensym;
    my $pid = open3(my $in, my $out, $err, $^X, $program, @_);
    close $in;
    local $/;
    my $json = <$out> // '';
    my $error = <$err> // '';
    close $out;
    close $err;
    waitpid($pid, 0);
    return ($? >> 8, length($json) ? decode_json($json) : undef, $error);
}

sub fixture {
    my ($data) = @_;
    my ($fh, $path) = tempfile(UNLINK => 1);
    print {$fh} encode_json($data);
    close $fh;
    return $path;
}

my ($status, $r, $stderr) = run('--as-of', '2027-03-11', $example);
is $status, 0, 'findings are informational by default';
is $stderr, '', 'valid input produces no diagnostics';
is_deeply $r->{findings}, {gap => 1, overlap => 1}, 'finds both issue types';
is_deeply $r->{territories}[0]{as_of}{revisions}, ['v1','v2'], 'overlap explains which revisions conflict';
is_deeply [map { $_->{state} } @{$r->{territories}[0]{segments}}], [qw(covered overlap covered gap covered)], 'ranges are ordered';
is scalar @{$r->{territories}[1]{segments}}, 2, 'adjacent versions create no extra segment';
is +(run('--strict', $example))[0], 1, 'strict mode signals findings';
($status, $r) = run('--as-of', '2027-03-15', $example);
is_deeply $r->{territories}[1]{as_of}{revisions}, ['v2'], 'switch date belongs to new revision only';
($status, $r) = run('--as-of', '2027-03-20', $example);
is_deeply [@{$r->{territories}[0]{as_of}}{qw(state revisions)}], ['gap', []], 'no version applies during the gap';
($status, undef, $stderr) = run('--as-of', '2027-04-01', $example);
is $status, 2, 'audit end is not included';
like $stderr, qr/within the audit horizon/, 'query error tells user the boundary';
my $data = {from=>'2028-02-28', until=>'2028-03-02', territories=>['extra','west'], revisions=>[
    {territory=>'west', id=>'active', from=>'2028-02-29', until=>undef},
    {territory=>'west', id=>'future', from=>'2028-03-02', until=>undef},
]};
($status, $r) = run('--as-of','2028-02-29',fixture($data));
is $status, 0, 'accepts real leap day';
is_deeply [$r->{territories}[0]{as_of}{state}, $r->{territories}[1]{as_of}{revisions}], ['gap',['active']], 'empty territory and out-of-horizon versions handled';
$data->{from} = '2027-02-29';
($status, undef, $stderr) = run(fixture($data));
is $status, 2, 'rejects impossible dates rather than normalizing';
like $stderr, qr/invalid date at from/, 'invalid date identifies field';
$data->{from} = '2028-02-28';
$data->{revisions}[1]{id} = 'active';
($status, undef, $stderr) = run(fixture($data));
is $status, 2, 'duplicate revision identifiers rejected per territory';
like $stderr, qr/duplicate revision active in west/, 'duplicate identifies offending revision';
$data->{revisions} = [{territory=>'west', id=>'all', from=>'2028-02-28', until=>undef}];
$data->{territories} = ['west'];
is +(run('--strict', fixture($data)))[0], 0, 'fully covered territory passes strict gate';
done_testing;
