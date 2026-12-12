class Scim::ServiceProviderConfigsController < Scim::BaseController
  def show
    render_scim({
      schemas: [ "urn:ietf:params:scim:schemas:core:2.0:ServiceProviderConfig" ],
      patch: { supported: true },
      bulk: { supported: false, maxOperations: 0, maxPayloadSize: 0 },
      filter: { supported: true, maxResults: MAX_COUNT },
      changePassword: { supported: false },
      sort: { supported: false },
      etag: { supported: false },
      authenticationSchemes: [ { type: "oauthbearertoken", name: "Bearer token", description: "Send the token as Authorization: Bearer <token>." } ],
      meta: { resourceType: "ServiceProviderConfig", location: scim_service_provider_config_url }
    })
  end
end
