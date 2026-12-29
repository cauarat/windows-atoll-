$photo = (Resolve-Path 'smoke/fotos/retrato.jpg').Path
Add-Type -AssemblyName System.Drawing
$big = "$env:TEMP\grande.png"
$b = New-Object System.Drawing.Bitmap 4000, 3000; $g = [System.Drawing.Graphics]::FromImage($b); $r = New-Object Random 7
foreach ($n in 1..9000) { $g.FillRectangle((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb($r.Next(256), $r.Next(256), $r.Next(256)))), $r.Next(4000), $r.Next(3000), 60, 45) }
$g.Dispose(); $b.Save($big); $b.Dispose()
"== debug, the test photo";  & smoke/sonda/target/debug/sonda.exe $photo 500
"== release, the test photo"; & smoke/sonda/target/release/sonda.exe $photo 500
"== release, a 12-megapixel photo, as a phone takes"; & smoke/sonda/target/release/sonda.exe $big 500
