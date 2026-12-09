#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use JSON;

use lib '../lib';
use lib 'lib';
use CCAI;
use HTTP::Response;

# Fake user agent that records the request and answers with a canned response
{
    package FakeUA;
    sub new { my ($c, %a) = @_; return bless { calls => 0, %a }, $c }
    sub request {
        my ($self, $req) = @_;
        $self->{calls}++;
        $self->{request} = $req;
        my $res = HTTP::Response->new($self->{code}, $self->{message}, undef, $self->{body});
        return $res;
    }
}

my $ccai = CCAI->new({ client_id => 'test-client-id', api_key => 'test-api-key' });

sub fake {
    my ($code, $message, $body) = @_;
    my $ua = FakeUA->new(code => $code, message => $message, body => $body);
    $ccai->{ua} = $ua;
    return $ua;
}

# ── SMS ──────────────────────────────────────────────────────────────────────

my $ua = fake(200, 'OK', '{"id":99,"status":"SENT"}');
my $res = $ccai->sms->send_to_contact('contact 1/x', 'Hi there');
ok($res->{success}, 'SMS send_to_contact succeeds');
is($res->{data}{id}, 99, 'SMS response is parsed');
is($ua->{request}->method, 'POST', 'SMS uses POST');
like($ua->{request}->uri, qr{/api/v2/messages/contact/contact%201%2Fx/send$}, 'SMS URL encodes the contact id');
is($ua->{request}->header('Authorization'), 'Bearer test-api-key', 'SMS sends the bearer token');
my $body = decode_json($ua->{request}->content);
is($body->{message}, 'Hi there', 'SMS body has the message');
ok(!exists $body->{pictureFileKey}, 'SMS body omits pictureFileKey when not given');

$ua = fake(200, 'OK', '{"id":"m1"}');
$ccai->sms->send_to_contact('c1', 'MMS', 'client/campaign/pic.png');
is(decode_json($ua->{request}->content)->{pictureFileKey}, 'client/campaign/pic.png', 'SMS body has pictureFileKey for MMS');

$ua = fake(200, 'OK', '{}');
$res = $ccai->sms->send_to_contact('', 'msg');
is($res->{success}, 0, 'SMS fails with empty contact id');
like($res->{error}, qr/Contact ID is required/, 'SMS empty contact id error');
$res = $ccai->sms->send_to_contact('c1', '');
like($res->{error}, qr/Message is required/, 'SMS empty message error');
is($ua->{calls}, 0, 'SMS invalid input makes no HTTP call');

for my $code (404, 400, 426) {
    fake($code, 'Error', '{"error":"x"}');
    $res = $ccai->sms->send_to_contact('c1', 'msg');
    is($res->{success}, 0, "SMS API error $code is reported");
    like($res->{error}, qr/API Error: $code/, "SMS error message has status $code");
}

# ── Email ────────────────────────────────────────────────────────────────────

$ua = fake(201, 'Created', '{"messageId":11,"campaignId":22,"contactId":"c 1","email":"a@b.com","subject":"Hi","senderEmail":"s@b.com","senderName":"S","replyEmail":"r@b.com","status":"PENDING"}');
$res = $ccai->email->send_to_contact('c 1', 'Hi', '<p>Body</p>');
ok($res->{success}, 'Email send_to_contact succeeds');
is($res->{data}{messageId}, 11, 'Email response is parsed');
is($res->{data}{status}, 'PENDING', 'Email status is parsed');
is($ua->{request}->method, 'POST', 'Email uses POST');
like($ua->{request}->uri, qr{/api/v1/contacts/c%201/send$}, 'Email URL encodes the contact id');
is($ua->{request}->header('AccountId'), 'test-client-id', 'Email sends AccountId');
is($ua->{request}->header('ClientId'), 'test-client-id', 'Email sends ClientId');
$body = decode_json($ua->{request}->content);
is($body->{subject}, 'Hi', 'Email body has the subject');
is($body->{message}, '<p>Body</p>', 'Email body has the message');
ok(!exists $body->{senderEmail} && !exists $body->{senderName} && !exists $body->{replyEmail}, 'Email body omits sender fields when not given');

$ua = fake(201, 'Created', '{"messageId":1}');
$ccai->email->send_to_contact('c1', 'Hi', 'x', 's@b.com', 'Sender', 'r@b.com');
$body = decode_json($ua->{request}->content);
is($body->{senderEmail}, 's@b.com', 'Email body has senderEmail');
is($body->{senderName}, 'Sender', 'Email body has senderName');
is($body->{replyEmail}, 'r@b.com', 'Email body has replyEmail');

$ua = fake(201, 'Created', '{}');
like($ccai->email->send_to_contact('', 's', 'm')->{error}, qr/Contact ID is required/, 'Email empty contact id error');
like($ccai->email->send_to_contact('c1', '', 'm')->{error}, qr/Subject is required/, 'Email empty subject error');
like($ccai->email->send_to_contact('c1', 's', '')->{error}, qr/Message content is required/, 'Email empty message error');
is($ua->{calls}, 0, 'Email invalid input makes no HTTP call');

fake(400, 'Bad Request', '{"error":"bad"}');
$res = $ccai->email->send_to_contact('c1', 's', 'm');
is($res->{success}, 0, 'Email API error is reported');
like($res->{error}, qr/API Error: 400/, 'Email error message has status');

$ua = fake(200, 'OK', '[{"senderEmail":"a@b.com","senderName":"A","replyEmail":"r@b.com","default":true},{"senderEmail":"c@d.com","senderName":"C","replyEmail":"r@d.com","default":false}]');
$res = $ccai->email->get_senders;
ok($res->{success}, 'get_senders succeeds');
is($ua->{request}->method, 'GET', 'get_senders uses GET');
like($ua->{request}->uri, qr{/api/v1/contacts/senders$}, 'get_senders URL');
is($ua->{request}->header('AccountId'), 'test-client-id', 'get_senders sends AccountId');
is(scalar @{ $res->{data} }, 2, 'get_senders returns both senders');
is($res->{data}[0]{senderEmail}, 'a@b.com', 'get_senders parses senderEmail');
ok($res->{data}[0]{default}, 'first sender is the default');

done_testing();
