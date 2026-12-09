package CCAI::SMS;

use strict;
use warnings;
use 5.016;

use Carp qw(croak);
use URI::Escape qw(uri_escape_utf8);

=head1 NAME

CCAI::SMS - SMS service for the CCAI API

=head1 SYNOPSIS

    my $sms = CCAI::SMS->new($ccai_instance);
    
    my $response = $sms->send(
        [{
            firstName => "John",
            lastName  => "Doe",
            phone      => "+15551234567"
        }],
        "Hello \${firstName} \${lastName}!",
        "Test Campaign"
    );

=head1 DESCRIPTION

CCAI::SMS handles sending SMS messages through the Cloud Contact AI platform.

=head1 METHODS

=head2 new($ccai)

Creates a new SMS service instance.

    my $sms = CCAI::SMS->new($ccai_instance);

=cut

sub new {
    my ($class, $ccai) = @_;
    
    croak "CCAI instance required" unless $ccai;
    
    my $self = {
        ccai => $ccai
    };
    
    bless $self, $class;
    return $self;
}

=head2 send(\@accounts, $message, $title, $sender_phone, \%options)

Send an SMS message to one or more recipients.

    my $response = $sms->send(
        [{
            firstName => "John",
            lastName  => "Doe",
            phone      => "+15551234567"
        }],
        "Hello \${firstName} \${lastName}!",
        "Test Campaign",
        undef,  # sender_phone
        {
            on_progress => sub { print "Status: $_[0]\n" }
        }
    );

Parameters:
- accounts: Array reference of recipient hash references
- message: The message to send (can include ${firstName} and ${lastName} variables)
- title: Campaign title
- sender_phone: Optional sender phone number
- options: Optional hash reference with settings

Each account hash should contain:
- firstName: Recipient's first name
- lastName: Recipient's last name
- phone: Recipient's phone number (E.164 format)
- data: Optional hash reference for variable substitution in message templates (wire: "data")
- messageData: Optional string forwarded as-is to your webhook handler (wire: "messageData")

Options hash can contain:
- on_progress: Optional callback for tracking progress

Returns a hash reference:
- success: 1 for success, 0 for failure
- data: Response data (on success)
- error: Error message (on failure)

=cut

sub send {
    my ($self, $accounts, $message, $title, $sender_phone, $options, $template_id) = @_;
    
    # Validate inputs
    unless ($accounts && ref $accounts eq 'ARRAY' && @$accounts > 0) {
        return {
            success => 0,
            error   => 'At least one account is required'
        };
    }
    
    unless ($message || defined $template_id) {
        return {
            success => 0,
            error   => 'Message is required'
        };
    }
    
    unless ($title) {
        return {
            success => 0,
            error   => 'Campaign title is required'
        };
    }
    
    # Validate each account has the required fields
    for my $i (0 .. $#$accounts) {
        my $account = $accounts->[$i];
        
        unless ($account->{firstName}) {
            return {
                success => 0,
                error   => "First name is required for account at index $i"
            };
        }
        
        unless ($account->{lastName}) {
            return {
                success => 0,
                error   => "Last name is required for account at index $i"
            };
        }
        
        unless ($account->{phone}) {
            return {
                success => 0,
                error   => "Phone number is required for account at index $i"
            };
        }
    }
    
    # Notify progress if callback provided
    if ($options && $options->{on_progress}) {
        $options->{on_progress}->('Preparing to send SMS');
    }
    
    my $endpoint = "/clients/" . $self->{ccai}->get_client_id() . "/campaigns/direct";

    # Map customData → messageData (API wire format)
    my @mapped_accounts = map {
        my %acc = %$_;
        if (exists $acc{customData}) {
            $acc{messageData} = delete $acc{customData};
        }
        \%acc;
    } @$accounts;

    my $campaign_data = {
        accounts => \@mapped_accounts,
        message  => $message,
        title    => $title
    };
    $campaign_data->{senderPhone} = $sender_phone if $sender_phone;
    $campaign_data->{templateId}  = $template_id  if defined $template_id;
    
    # Notify progress if callback provided
    if ($options && $options->{on_progress}) {
        $options->{on_progress}->('Sending SMS');
    }
    
    # Make the API request
    my $response = $self->{ccai}->request('POST', $endpoint, $campaign_data);
    
    # Notify progress if callback provided
    if ($options && $options->{on_progress}) {
        if ($response->{success}) {
            $options->{on_progress}->('SMS sent successfully');
        } else {
            $options->{on_progress}->('SMS sending failed');
        }
    }
    
    return $response;
}

=head2 send_single($firstName, $lastName, $phone, $message, $title, \%options, \%data, $message_data, $sender_phone)

Send a single SMS message to one recipient.

    my $response = $sms->send_single(
        "Jane",
        "Smith",
        "+15559876543",
        "Hi \${firstName}, from \${city}!",
        "Single Message Test",
        undef,                                        # options
        { city => "Miami", plan => "premium" },       # data (template variables → wire: "data")
        '{"orderId":"123","source":"checkout"}'       # message_data (webhook payload → wire: "messageData")
    );

Parameters:
- firstName: Recipient's first name
- lastName: Recipient's last name
- phone: Recipient's phone number (E.164 format)
- message: The message to send (can include ${firstName}, ${lastName}, and any key from data)
- title: Campaign title
- options: Optional hash reference with settings
- data: Optional hash reference for variable substitution in message templates (sent as "data")
- message_data: Optional string forwarded as-is to your webhook handler (sent as "messageData")
- sender_phone: Optional sender phone number

Returns a hash reference:
- success: 1 for success, 0 for failure
- data: Response data (on success)
- error: Error message (on failure)

=cut

sub send_single {
    my ($self, $firstName, $lastName, $phone, $message, $title, $options, $data, $message_data, $sender_phone) = @_;

    my $account = {
        firstName => $firstName,
        lastName  => $lastName,
        phone     => $phone
    };

    # Add data (template variable substitution) if provided
    if ($data && ref $data eq 'HASH') {
        $account->{data} = $data;
    }

    # Add messageData (webhook payload string) if provided
    if (defined $message_data && $message_data ne '') {
        $account->{messageData} = $message_data;
    }

    return $self->send([$account], $message, $title, $sender_phone, $options);
}

=head2 send_with_template(\@accounts, $template_id, $title, $sender_phone, \%options)

Send SMS using a pre-approved template (for template-controlled accounts).

=cut

sub send_with_template {
    my ($self, $accounts, $template_id, $title, $sender_phone, $options) = @_;
    return $self->send($accounts, '', $title, $sender_phone, $options, $template_id);
}

=head2 send_single_with_template($firstName, $lastName, $phone, $template_id, $title, $sender_phone, \%options)

Send SMS to a single recipient using a pre-approved template.

=cut

sub send_single_with_template {
    my ($self, $firstName, $lastName, $phone, $template_id, $title, $sender_phone, $options) = @_;
    my $account = { firstName => $firstName, lastName => $lastName, phone => $phone };
    return $self->send_with_template([$account], $template_id, $title, $sender_phone, $options);
}

=head2 send_to_contact($contact_id, $message, $picture_file_key)

Send a single SMS (or MMS when C<$picture_file_key> is given) to an existing contact.

    my $response = $sms->send_to_contact('contact-id-123', 'Hello from the SDK!');

    # MMS: pass the file key of an uploaded picture
    $response = $sms->send_to_contact('contact-id-123', 'Check this out!', 'clientId/campaign/photo.png');

Parameters:
- contact_id: Contact ID (the contact's userClientId is also accepted by the API)
- message: Message content
- picture_file_key: Optional file key of an uploaded picture

Returns a hash reference:
- success: 1 for success, 0 for failure
- data: Response data (on success)
- error: Error message (on failure; for example "API Error: 404 ..." when the contact does not exist)

Empty C<contact_id> or C<message> fail locally and no HTTP call is made.

=cut

sub send_to_contact {
    my ($self, $contact_id, $message, $picture_file_key) = @_;

    unless (defined $contact_id && $contact_id ne '') {
        return { success => 0, error => 'Contact ID is required' };
    }
    unless (defined $message && $message ne '') {
        return { success => 0, error => 'Message is required' };
    }

    my $endpoint = '/v2/messages/contact/' . uri_escape_utf8($contact_id) . '/send';
    my $body = { message => $message };
    $body->{pictureFileKey} = $picture_file_key if defined $picture_file_key && $picture_file_key ne '';

    return $self->{ccai}->request('POST', $endpoint, $body);
}

1;

__END__

=head1 AUTHOR

CloudContactAI LLC

=head1 LICENSE

MIT License

Copyright (c) 2026 CloudContactAI LLC

=cut
