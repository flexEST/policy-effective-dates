#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
use Time::Local 1.27 qw(timegm_modern);
use Getopt::Long qw(GetOptions);

sub day {
    my ($value, $where) = @_;
    die "invalid date at $where; expected YYYY-MM-DD\n"
        unless defined($value) && !ref($value) && $value =~ /\A([0-9]{4})-([0-9]{2})-([0-9]{2})\z/;
    my ($y, $m, $d) = ($1 + 0, $2 + 0, $3 + 0);
    die "invalid date at $where\n" if $y < 1900 || $y > 9998 || $m < 1 || $m > 12 || $d < 1 || $d > 31;
    my $seconds = eval { timegm_modern(0, 0, 0, $d, $m - 1, $y) };
    die "invalid date at $where\n" if $@ || !defined($seconds);
    my @actual = gmtime($seconds);
    die "invalid date at $where\n" unless $actual[5] + 1900 == $y && $actual[4] + 1 == $m && $actual[3] == $d;
    return int($seconds / 86400);
}

sub stamp {
    my ($n) = @_;
    my @date = gmtime($n * 86400);
    return sprintf '%04d-%02d-%02d', $date[5]+1900, $date[4]+1, $date[3];
}

sub token {
    my ($value, $where) = @_;
    die "invalid identifier at $where\n"
        unless defined($value) && !ref($value) && $value =~ /\A[a-zA-Z][a-zA-Z0-9_.-]{0,63}\z/;
    return $value;
}

sub span {
    my ($start, $end, $active) = @_;
    my @revisions = sort keys %$active;
    return {from => stamp($start), until => stamp($end),
            state => !@revisions ? 'gap' : @revisions > 1 ? 'overlap' : 'covered',
            revisions => \@revisions};
}

sub audit {
    my ($data, $asof) = @_;
    die "expected an object with from, until, territories and revisions\n" unless ref($data) eq 'HASH';
    my ($first, $last) = map { day($data->{$_}, $_) } qw(from until);
    die "audit horizon must satisfy from < until\n" unless $first < $last;
    my $query = defined($asof) ? day($asof, '--as-of') : undef;
    die "--as-of must be within the audit horizon\n" if defined($query) && ($query < $first || $query >= $last);
    die "territories must be a non-empty array\n" unless ref($data->{territories}) eq 'ARRAY' && @{$data->{territories}};
    die "revisions must be an array\n" unless ref($data->{revisions}) eq 'ARRAY';
    my (%events, %seen);
    for my $name (@{$data->{territories}}) {
        my $t = token($name, 'territories');
        die "duplicate territory $t\n" if exists $events{$t};
        $events{$t} = {$first => {}, $last => {}};
    }
    my $i = 0;
    for my $row (@{$data->{revisions}}) {
        ++$i;
        die "revision $i must be an object\n" unless ref($row) eq 'HASH';
        my ($t, $id) = map { token($row->{$_}, "revision $i $_") } qw(territory id);
        die "unknown territory $t in revision $i\n" unless exists $events{$t};
        die "duplicate revision $id in $t\n" if $seen{$t}{$id}++;
        my $from = day($row->{from}, "revision $i from");
        die "revision $i must set until (null for ongoing)\n" unless exists $row->{until};
        my $until = defined($row->{until}) ? day($row->{until}, "revision $i until") : undef;
        die "revision $i must satisfy from < until\n" if defined($until) && $until <= $from;
        $from = $first if $from < $first;
        $until = $last if !defined($until) || $until > $last;
        next if $from >= $until;
        $events{$t}{$from}{$id} = 1;
        $events{$t}{$until}{$id} = 0;
    }

    my @territories;
    my %totals = (gap => 0, overlap => 0);
    for my $t (sort keys %events) {
        my @boundaries = sort { $a <=> $b } keys %{$events{$t}};
        my (@segments, %active, $applies);
        for my $j (0 .. $#boundaries-1) {
            my ($start, $end) = @boundaries[$j,$j+1];
            while (my ($id, $present) = each %{$events{$t}{$start}}) {
                if ($present) { $active{$id} = 1 } else { delete $active{$id} }
            }
            my $segment = span($start, $end, \%active);
            push @segments, $segment;
            $totals{$segment->{state}}++ if $segment->{state} ne 'covered';
            $applies = $segment if defined($query) && $query >= $start && $query < $end;
        }
        push @territories, {territory => $t, segments => \@segments,
            defined($query) ? (as_of => {date => $asof, %$applies}) : ()};
    }
    return {from => stamp($first), until => stamp($last), findings => \%totals, territories => \@territories};
}

sub main {
    my ($date, $strict, $help);
    die "invalid options\n" unless GetOptions('as-of=s' => \$date, 'strict' => \$strict, 'help' => \$help);
    if ($help) {
        print "Usage: perl audit.pl [--as-of YYYY-MM-DD] [--strict] POLICY.json\n";
        return 0;
    }
    die "usage: perl audit.pl [--as-of YYYY-MM-DD] [--strict] POLICY.json\n" unless @ARGV == 1;
    open my $fh, '<:raw', $ARGV[0] or die "cannot read input: $!\n";
    my $input = '';
    while (1) {
        my $read = read $fh, my $chunk, 65536;
        die "cannot read input: $!\n" unless defined $read;
        last if $read == 0;
        $input .= $chunk;
        die "input exceeds 2 MiB\n" if length($input) > 2097152;
    }
    close $fh;
    my $data = eval { JSON::PP->new->utf8->decode($input) };
    die "invalid JSON input\n" if $@;
    my $report = audit($data, $date);
    print JSON::PP->new->canonical->pretty->utf8->encode($report);
    return $strict && ($report->{findings}{gap} || $report->{findings}{overlap}) ? 1 : 0;
}

my $rc = eval { main() };
if ($@) { print STDERR "policy-effective-dates: $@"; exit 2; }
exit $rc;
