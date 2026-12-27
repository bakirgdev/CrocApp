# Export compliance research

Why both App Store Info.plists set `ITSAppUsesNonExemptEncryption` to `false`, and why France is left out of App Store availability. The plist rule is in `../RELEASING.md`, "Export compliance". The answers to give in App Store Connect are in `app-store-listing.md`, "Export compliance". This file holds the evidence behind both.

The sources were last read in November 2026. Apple's, ANSSI's and eCFR's pages change, so re-read them before you act on anything here. The App Store Connect encryption screens could not be read, so their wording below comes from third parties and is marked as such. This is research, not legal advice.

## Documented facts (Apple)

- If an app "uses, accesses, contains, implements, or incorporates encryption", it is an export of encryption software, subject to US export rules and to the import rules of the countries where it is distributed. Apple: "you're responsible for all liabilities associated with misinterpretation of export regulations or claiming exemption inaccurately."
- Apple's table ("Export compliance documentation for encryption") has three rows:
  - Encryption limited to the operating system needs no documentation.
  - "An industry standard algorithm, not provided within the Apple operating system" needs the French encryption declaration uploaded.
  - Proprietary algorithms not accepted by IEEE, IETF or ITU need a CCATS and the French declaration.
- The table's footnote: the French form "is only required if you're distributing your app on the App Store in France."
- The Info.plist key: set `ITSAppUsesNonExemptEncryption` to NO if the app, "including any third-party libraries it links against", uses no encryption "or if it only uses forms of encryption that are exempt from export compliance documentation requirements". The same pages say the key lets you skip the questions on each submission.
- After Apple approves uploaded documentation, it issues a code for `ITSEncryptionExportComplianceCode`.
- On France, Apple says the controls focus on "Secure Storage, Secure Communications, and Security Anti-Virus applications. Exemptions include Banking and Medical applications." CrocApp is secure communications (inferred).
- Apple's definition of "non-standard cryptography": proprietary or unpublished cryptographic functionality, including algorithms or protocols not adopted or approved by a duly recognized standards body (IEEE, IETF, ISO, ITU, ETSI, 3GPP, TIA, GSMA) and not otherwise published.

## Documented facts (US law)

- 15 CFR 742.15(b): publicly available encryption source code (ECCN 5D002) "is not subject to the EAR".
- If that code provides or performs "non-standard cryptography", its publisher must notify BIS and the NSA ENC coordinator by email (`crypt@bis.doc.gov`, `enc@nsa.gov`) with the code's internet location, and again when the location or the cryptographic functionality changes.
- 15 CFR 734.3, note: publicly available encryption object code is not subject to the EAR when its source meets the 742.15(b) criteria.
- The eCFR pages read carry amendment citations up to 89 FR 23885 (742.15) and 61 FR 12746 (734.3). Whether later amendments changed these paragraphs is unknown.

## Documented facts (France)

- ANSSI: "L'utilisation d'un moyen de cryptologie est libre. En revanche, la fourniture, l'importation, le transfert intracommunautaire et l'exportation d'un moyen de cryptologie sont soumis, sauf exception, à déclaration ou à demande d'autorisation." The duty falls on "le fournisseur ou le primo-importateur".
- Décret 2007-663, read in its 2007 text and later in the consolidated text on Légifrance:

  | Article | Rule |
  | --- | --- |
  | 3 | Supplying a cryptology means that does more than authenticate or protect integrity needs a prior declaration, unless Annex 1 dispenses it |
  | 4 | File "un mois au moins avant l'opération". ANSSI issues a receipt with a registration number |
  | 5 | After one month of silence the declarant may proceed. ANSSI may issue an attestation sooner |
  | 6 | A supplier's declaration also covers the intermediaries that distribute the means. This is why Apple, as distributor, asks for it |
  | 7 | Within a year the Prime Minister may ask for the technical characteristics and the source code |
  | Annex 1 | Dispenses smart cards, broadcast receivers, banking equipment, the network encryption of mobile phones, copy protection and similar. File transfer and secure communication software is not in it, and neither is free or open-source software |

- So a declaration is needed to offer CrocApp in France: AES-GCM encryption of the payload is not authentication only, and no Annex 1 dispense applies.
- The declarant is the supplier, which here is the owner.
- The form is "Déclaration relative à un moyen de cryptologie" on demarche.numerique.gouv.fr, with a PDF form as the alternative.
- An older ANSSI page lists the file contents: a company presentation, a Kbis under 3 months old "or equivalent for foreign entities", a brochure, a technical description and guides. Its contact address is `controle@ssi.gouv.fr`.
- No fee was found. The decree sets no expiry for the attestation.
- cyber.gouv.fr blocked automated reads on the second pass, so the ANSSI pages were read once only.

## Project facts

- Only the two App Store Info.plists set the key: `app/Config/CrocApp-Info.plist` and `app/Config/CrocApp-macOS-Info.plist`. The `CrocApp Direct` and share extension plists do not.
- All the cryptography is croc's. CrocApp adds none and offers no algorithm, curve or key length setting (`what-is-croc.md`, "PAKE" and "Encryption").
- croc links the `siec` curve, which no standards body published. CrocApp never offers or requests it, but a sender adopts its receiver's curve, so a CLI receiver can make a CrocApp sender use it (`../RELEASING.md`, "Export compliance").
- The engine is built without Tailcat, so its WireGuard path is not in the binary (`crocmobile-bridge.md`, "Transport and Tailcat"). The package list of the build was checked against an earlier croc 11 release, not re-checked since.
- The app source is public under MIT, and so are the Go modules it links. That the whole build therefore counts as "publicly available" is inferred.

## Inference

- **`false` is consistent with Apple's own table only while France is excluded.** The key means "only exempt forms". The table makes the French declaration the documentation for standard algorithms outside the operating system, and drops the requirement outside France. With France available, `false` would claim that no documentation is needed where Apple's table says it is.
- Apple's table has no open-source branch. The open-source exemption is a US-law argument that Apple accepts through the plist key. Apple's table and the French decree do not mention it.
- The French requirement probably applies to a free open-source app that an individual supplies from outside France, because the decree turns on "fourniture" and Annex 1 has no open-source dispense. Whether ANSSI treats such an app differently in practice is unknown.
- No US self-classification report and no BIS or NSA email is expected while the cryptography is standard and published. See "Unknown" for the two parts that may not be.

## Unknown

- The exact questions App Store Connect shows today. Apple's help pages describe them but do not list them. The wording in `app-store-listing.md` comes from third-party forum threads, not from Apple.
- Whether App Store Connect accepts a French declaration receipt, an attestation, or only the form, and whether App Review rejects `false` when France is available.
- Whether croc's key exchange counts as "non-standard cryptography" for the 742.15(b) notification. AES-GCM, HKDF, HMAC and the NIST curves are standard. Two parts are less clear:
  - `siec`, which is published but not by a standards body, and which only a CLI receiver can bring into a transfer.
  - The post-quantum hybrid key exchange that croc 11 now uses by default, which follows an IETF draft (`what-is-croc.md`, "PAKE"). It arrived after this research and was not assessed.
- Whether other countries have import rules that matter. Apple's pages mention only France.
- How ANSSI treats a foreign individual, who has no Kbis, and how long it takes in practice. Reports range from weeks to six months.

## Conflicts between sources

- Apple's plist wording ("exempt from export compliance documentation requirements") and Apple's own table (standard algorithms outside the operating system need the French declaration) conflict when France is available. They agree when France is excluded.
- Third-party guides say a one-month wait applies and that France stays out until a complete file is received. The ANSSI pages read do not say so, but articles 4 and 5 of the decree do.
- A developer blog (Cryptomator, found by search, not read) says a US ERN may also be needed. Apple's table names CCATS only for proprietary algorithms and mentions no ERN. Not resolved.

## Adding France

No declaration is planned, so France stays out. What it would take:

1. Ask `controle@ssi.gouv.fr` first: can a non-French individual file, what replaces the Kbis, does free open-source software change anything, and can the file be in English. Cryptomator, also open source, filed in English in 2016 and is the closest precedent.
2. Prepare the file: an identity document, a user guide, and a technical description of the cryptography written from `what-is-croc.md`, "PAKE" and "Encryption".
3. File the declaration and keep the receipt.
4. Upload the attestation in App Store Connect under App Information, App Encryption Documentation. Apple returns a code, reportedly within about two business days (not verified).
5. Set `ITSAppUsesNonExemptEncryption` to `true` and add `ITSEncryptionExportComplianceCode` in both App Store Info.plists, then upload new builds.
6. Add France in Pricing and Availability, and update `app-store-listing.md`, "Availability", and `../RELEASING.md`, "Export compliance".

Two traps:

- The `CrocApp Direct` disk image is arguably already supplied into France without a declaration (inferred).
- A croc update that changes the cryptography means re-checking this file, and any declaration made from it.

## Sources

- Overview of export compliance: https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance
- Export compliance documentation for encryption (the table): https://developer.apple.com/help/app-store-connect/reference/export-compliance-documentation-for-encryption
- Determine and upload app encryption documentation: https://developer.apple.com/help/app-store-connect/manage-app-information/determine-and-upload-app-encryption-documentation
- Complying with encryption export regulations (the key's meaning): https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations
- Provide export compliance information for beta builds: https://developer.apple.com/help/app-store-connect/test-a-beta-version/provide-export-compliance-information-for-beta-builds
- ANSSI, contrôle relatif à un moyen de cryptologie: https://cyber.gouv.fr/reglementation/reglementation-identite-confiance-numerique/controles-reglementaires-cryptographie/controle-moyen-de-cryptologie/
- ANSSI, formulaires: https://cyber.gouv.fr/reglementation/reglementation-identite-confiance-numerique/controles-reglementaires-cryptographie/controle-moyen-de-cryptologie/controle-reglementaire-cryptographie-formulaires/
- ANSSI, FAQ (file contents): https://cyber.gouv.fr/reglementation/reglementation-identite-confiance-numerique/controles-reglementaires-cryptographie/controle-moyen-de-cryptologie/faq-demande-dautorisation/
- Décret 2007-663, 2007 text (PDF): https://www.arcep.fr/fileadmin/reprise/textes/decrets/d2007-663.pdf
- Décret 2007-663, consolidated text: Légifrance
- 15 CFR 742.15: https://www.ecfr.gov/current/title-15/part-742/section-742.15
- 15 CFR 734.3: https://www.ecfr.gov/current/title-15/part-734/section-734.3
- 15 CFR 772.1 (non-standard cryptography): https://www.ecfr.gov/current/title-15/part-772/section-772.1
- Third party, App Store Connect question wording: https://developer.apple.com/forums/thread/127505
- Third party, French filing practice: https://developer.apple.com/forums/thread/741830 and https://gist.github.com/safaiyeh/f6ee55b19eeaa81354275046803e69af
