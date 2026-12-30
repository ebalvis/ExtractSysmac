param(
    [Parameter(Mandatory = $true)][string]$Xml,
    [Parameter(Mandatory = $true)][string]$Xsd
)
$ErrorActionPreference = 'Stop'
$reader = $null
try {
    $schemas = [System.Xml.Schema.XmlSchemaSet]::new()
    $schemas.XmlResolver = $null
    $schemaSettings = [System.Xml.XmlReaderSettings]::new()
    $schemaSettings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
    $schemaSettings.XmlResolver = $null
    $schemaReader = [System.Xml.XmlReader]::Create($Xsd, $schemaSettings)
    try {
        $schema = [System.Xml.Schema.XmlSchema]::Read($schemaReader, $null)
        $schemas.Add($schema) | Out-Null
    } finally { $schemaReader.Dispose() }
    $schemas.Compile()
    $settings = [System.Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $settings.Schemas = $schemas
    $settings.ValidationType = [System.Xml.ValidationType]::Schema
    $settings.ValidationFlags = [System.Xml.Schema.XmlSchemaValidationFlags]::ReportValidationWarnings
    # Treat warnings (including an unknown root namespace) as validation failure.
    $settings.add_ValidationEventHandler({
        param($sender, $eventArgs)
        throw $eventArgs.Message
    })
    $reader = [System.Xml.XmlReader]::Create($Xml, $settings)
    while ($reader.Read()) { }
    Write-Output 'XML valido contra el XSD indicado. Importacion Sysmac no verificada.'
} catch {
    Write-Error $_
    exit 1
} finally {
    if ($null -ne $reader) { $reader.Dispose() }
}
