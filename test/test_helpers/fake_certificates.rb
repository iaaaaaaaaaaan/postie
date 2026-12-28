# A root that postie trusts in the tests signs the certificates of the servers. Amazon SNS signs with one of its own.
module FakeCertificates
  extend self

  Pair = Data.define(:certificate, :key)

  def root
    @root ||= certify("Root", ec_key, ca: true)
  end

  def signer
    @signer ||= certify("sns.amazonaws.com", rsa_key)
  end

  def certify(name, key = ec_key, by: nil, ca: false, from: today - 1.day, till: today + 1.year)
    certificate = OpenSSL::X509::Certificate.new
    certificate.version = 2
    certificate.serial = SecureRandom.random_number(1 << 64)
    certificate.subject = OpenSSL::X509::Name.new([ [ "CN", name ] ])
    certificate.issuer = by ? by.certificate.subject : certificate.subject
    certificate.public_key = key
    certificate.not_before, certificate.not_after = from, till
    certificate.add_extension extension("basicConstraints", "CA:#{ca.to_s.upcase}", true)
    certificate.add_extension extension("subjectAltName", "DNS:#{name}")
    certificate.sign(by ? by.key : key, "SHA256")

    Pair.new(certificate, key)
  end

  def rsa_key
    @rsa_key ||= OpenSSL::PKey::RSA.new(2048)
  end

  private
    # TLS goes by the clock of the computer, also while a test travels.
    def today
      Time.at(Process.clock_gettime(Process::CLOCK_REALTIME))
    end

    def ec_key
      OpenSSL::PKey::EC.generate("prime256v1")
    end

    def extension(...)
      OpenSSL::X509::ExtensionFactory.new.create_extension(...)
    end
end
