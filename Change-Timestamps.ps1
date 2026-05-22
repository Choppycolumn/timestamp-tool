Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

[System.Windows.Forms.Application]::EnableVisualStyles()

function Add-Target {
    param(
        [System.Windows.Forms.ListBox]$ListBox,
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return
    }

    $resolved = [System.IO.Path]::GetFullPath($Path)
    if (-not (Test-Path -LiteralPath $resolved)) {
        return
    }

    foreach ($item in $ListBox.Items) {
        if ([string]::Equals([string]$item, $resolved, [System.StringComparison]::OrdinalIgnoreCase)) {
            return
        }
    }

    [void]$ListBox.Items.Add($resolved)
}

function Get-ItemsToUpdate {
    param(
        [System.Windows.Forms.ListBox]$ListBox,
        [bool]$RecurseFolders
    )

    $paths = New-Object 'System.Collections.Generic.List[string]'

    foreach ($target in $ListBox.Items) {
        $targetPath = [string]$target
        if (-not (Test-Path -LiteralPath $targetPath)) {
            continue
        }

        $paths.Add($targetPath)

        if ($RecurseFolders -and (Test-Path -LiteralPath $targetPath -PathType Container)) {
            $children = Get-ChildItem -LiteralPath $targetPath -Force -Recurse -ErrorAction Stop
            foreach ($child in $children) {
                $paths.Add($child.FullName)
            }
        }
    }

    $deduped = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($path in $paths) {
        if ($seen.Add($path)) {
            $deduped.Add($path)
        }
    }

    return $deduped
}

function Set-ItemTimes {
    param(
        [string]$Path,
        [Nullable[datetime]]$CreationTime,
        [Nullable[datetime]]$ModifiedTime
    )

    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop

    if ($CreationTime.HasValue) {
        $item.CreationTime = $CreationTime.Value
    }

    if ($ModifiedTime.HasValue) {
        $item.LastWriteTime = $ModifiedTime.Value
    }
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Timestamp Tool'
$form.StartPosition = 'CenterScreen'
$form.MinimumSize = New-Object System.Drawing.Size(760, 560)
$form.Size = New-Object System.Drawing.Size(860, 620)

$main = New-Object System.Windows.Forms.TableLayoutPanel
$main.Dock = 'Fill'
$main.Padding = New-Object System.Windows.Forms.Padding(12)
$main.RowCount = 5
$main.ColumnCount = 1
$main.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 36)))
$main.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 45)))
$main.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 116)))
$main.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 48)))
$main.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 55)))
$form.Controls.Add($main)

$header = New-Object System.Windows.Forms.Label
$header.Text = 'Select files/folders, choose timestamps, then apply.'
$header.Dock = 'Fill'
$header.Font = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
$header.TextAlign = 'MiddleLeft'
$main.Controls.Add($header, 0, 0)

$targetsPanel = New-Object System.Windows.Forms.TableLayoutPanel
$targetsPanel.Dock = 'Fill'
$targetsPanel.ColumnCount = 2
$targetsPanel.RowCount = 1
$targetsPanel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
$targetsPanel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 132)))
$main.Controls.Add($targetsPanel, 0, 1)

$targetList = New-Object System.Windows.Forms.ListBox
$targetList.Dock = 'Fill'
$targetList.HorizontalScrollbar = $true
$targetList.AllowDrop = $true
$targetsPanel.Controls.Add($targetList, 0, 0)

$buttons = New-Object System.Windows.Forms.FlowLayoutPanel
$buttons.Dock = 'Fill'
$buttons.FlowDirection = 'TopDown'
$buttons.WrapContents = $false
$buttons.Padding = New-Object System.Windows.Forms.Padding(8, 0, 0, 0)
$targetsPanel.Controls.Add($buttons, 1, 0)

$addFilesButton = New-Object System.Windows.Forms.Button
$addFilesButton.Text = 'Add files'
$addFilesButton.Width = 112
$addFilesButton.Height = 30
$buttons.Controls.Add($addFilesButton)

$addFolderButton = New-Object System.Windows.Forms.Button
$addFolderButton.Text = 'Add folder'
$addFolderButton.Width = 112
$addFolderButton.Height = 30
$buttons.Controls.Add($addFolderButton)

$removeButton = New-Object System.Windows.Forms.Button
$removeButton.Text = 'Remove'
$removeButton.Width = 112
$removeButton.Height = 30
$buttons.Controls.Add($removeButton)

$clearButton = New-Object System.Windows.Forms.Button
$clearButton.Text = 'Clear'
$clearButton.Width = 112
$clearButton.Height = 30
$buttons.Controls.Add($clearButton)

$settings = New-Object System.Windows.Forms.TableLayoutPanel
$settings.Dock = 'Fill'
$settings.ColumnCount = 3
$settings.RowCount = 3
$settings.Padding = New-Object System.Windows.Forms.Padding(0, 8, 0, 0)
$settings.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 150)))
$settings.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 240)))
$settings.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
$main.Controls.Add($settings, 0, 2)

$setCreationCheck = New-Object System.Windows.Forms.CheckBox
$setCreationCheck.Text = 'Set creation time'
$setCreationCheck.Checked = $true
$setCreationCheck.Dock = 'Fill'
$settings.Controls.Add($setCreationCheck, 0, 0)

$creationPicker = New-Object System.Windows.Forms.DateTimePicker
$creationPicker.Format = 'Custom'
$creationPicker.CustomFormat = 'yyyy-MM-dd HH:mm:ss'
$creationPicker.ShowUpDown = $true
$creationPicker.Width = 210
$settings.Controls.Add($creationPicker, 1, 0)

$creationNowButton = New-Object System.Windows.Forms.Button
$creationNowButton.Text = 'Now'
$creationNowButton.Width = 72
$settings.Controls.Add($creationNowButton, 2, 0)

$setModifiedCheck = New-Object System.Windows.Forms.CheckBox
$setModifiedCheck.Text = 'Set modified time'
$setModifiedCheck.Checked = $true
$setModifiedCheck.Dock = 'Fill'
$settings.Controls.Add($setModifiedCheck, 0, 1)

$modifiedPicker = New-Object System.Windows.Forms.DateTimePicker
$modifiedPicker.Format = 'Custom'
$modifiedPicker.CustomFormat = 'yyyy-MM-dd HH:mm:ss'
$modifiedPicker.ShowUpDown = $true
$modifiedPicker.Width = 210
$settings.Controls.Add($modifiedPicker, 1, 1)

$modifiedNowButton = New-Object System.Windows.Forms.Button
$modifiedNowButton.Text = 'Now'
$modifiedNowButton.Width = 72
$settings.Controls.Add($modifiedNowButton, 2, 1)

$recurseCheck = New-Object System.Windows.Forms.CheckBox
$recurseCheck.Text = 'Apply recursively to folder contents'
$recurseCheck.Checked = $false
$recurseCheck.AutoSize = $true
$settings.SetColumnSpan($recurseCheck, 3)
$settings.Controls.Add($recurseCheck, 0, 2)

$actionPanel = New-Object System.Windows.Forms.FlowLayoutPanel
$actionPanel.Dock = 'Fill'
$actionPanel.FlowDirection = 'LeftToRight'
$main.Controls.Add($actionPanel, 0, 3)

$applyButton = New-Object System.Windows.Forms.Button
$applyButton.Text = 'Apply timestamps'
$applyButton.Width = 140
$applyButton.Height = 32
$actionPanel.Controls.Add($applyButton)

$openLocationButton = New-Object System.Windows.Forms.Button
$openLocationButton.Text = 'Open script folder'
$openLocationButton.Width = 132
$openLocationButton.Height = 32
$actionPanel.Controls.Add($openLocationButton)

$logBox = New-Object System.Windows.Forms.TextBox
$logBox.Dock = 'Fill'
$logBox.Multiline = $true
$logBox.ScrollBars = 'Vertical'
$logBox.ReadOnly = $true
$main.Controls.Add($logBox, 0, 4)

$appendLog = {
    param([string]$Message)
    $timestamp = Get-Date -Format 'HH:mm:ss'
    $logBox.AppendText("[$timestamp] $Message`r`n")
}

$targetList.Add_DragEnter({
    if ($_.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
        $_.Effect = [System.Windows.Forms.DragDropEffects]::Copy
    }
})

$targetList.Add_DragDrop({
    $dropped = $_.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)
    foreach ($path in $dropped) {
        Add-Target -ListBox $targetList -Path $path
    }
})

$addFilesButton.Add_Click({
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Multiselect = $true
    $dialog.CheckFileExists = $true
    $dialog.Title = 'Select files'
    if ($dialog.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
        foreach ($path in $dialog.FileNames) {
            Add-Target -ListBox $targetList -Path $path
        }
    }
})

$addFolderButton.Add_Click({
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = 'Select a folder. Repeat this action to add more folders.'
    $dialog.ShowNewFolderButton = $false
    if ($dialog.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
        Add-Target -ListBox $targetList -Path $dialog.SelectedPath
    }
})

$removeButton.Add_Click({
    $selected = @($targetList.SelectedItems)
    foreach ($item in $selected) {
        $targetList.Items.Remove($item)
    }
})

$clearButton.Add_Click({
    $targetList.Items.Clear()
})

$creationNowButton.Add_Click({
    $creationPicker.Value = Get-Date
})

$modifiedNowButton.Add_Click({
    $modifiedPicker.Value = Get-Date
})

$setCreationCheck.Add_CheckedChanged({
    $creationPicker.Enabled = $setCreationCheck.Checked
    $creationNowButton.Enabled = $setCreationCheck.Checked
})

$setModifiedCheck.Add_CheckedChanged({
    $modifiedPicker.Enabled = $setModifiedCheck.Checked
    $modifiedNowButton.Enabled = $setModifiedCheck.Checked
})

$openLocationButton.Add_Click({
    Start-Process explorer.exe -ArgumentList "/select,`"$PSCommandPath`""
})

$applyButton.Add_Click({
    if ($targetList.Items.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show($form, 'Add at least one file or folder.', 'Nothing selected', 'OK', 'Information') | Out-Null
        return
    }

    if (-not $setCreationCheck.Checked -and -not $setModifiedCheck.Checked) {
        [System.Windows.Forms.MessageBox]::Show($form, 'Select at least one timestamp to update.', 'Nothing to update', 'OK', 'Information') | Out-Null
        return
    }

    try {
        $items = Get-ItemsToUpdate -ListBox $targetList -RecurseFolders $recurseCheck.Checked
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, 'Failed to read selected folder', 'OK', 'Error') | Out-Null
        return
    }

    if ($items.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show($form, 'No existing files or folders were found.', 'Nothing to update', 'OK', 'Information') | Out-Null
        return
    }

    $message = "This will update $($items.Count) item(s). Continue?"
    $confirm = [System.Windows.Forms.MessageBox]::Show($form, $message, 'Confirm timestamp update', 'YesNo', 'Warning')
    if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) {
        return
    }

    $creationTime = $null
    $modifiedTime = $null

    if ($setCreationCheck.Checked) {
        $creationTime = [datetime]$creationPicker.Value
    }

    if ($setModifiedCheck.Checked) {
        $modifiedTime = [datetime]$modifiedPicker.Value
    }

    $success = 0
    $failed = 0
    foreach ($path in $items) {
        try {
            Set-ItemTimes -Path $path -CreationTime $creationTime -ModifiedTime $modifiedTime
            $success++
            & $appendLog "Updated: $path"
        }
        catch {
            $failed++
            & $appendLog "Failed: $path - $($_.Exception.Message)"
        }
    }

    [System.Windows.Forms.MessageBox]::Show($form, "Done. Updated: $success. Failed: $failed.", 'Finished', 'OK', 'Information') | Out-Null
})

& $appendLog 'Ready. You can also drag files or folders into the list.'

[void]$form.ShowDialog()
