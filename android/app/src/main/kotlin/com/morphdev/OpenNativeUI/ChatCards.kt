package com.morphdev.OpenNativeUI

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketAskUser
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketAskUserOption
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketToolApproval
import androidx.compose.ui.res.stringResource

@Composable
fun ApprovalCard(
    approval: SocketToolApproval,
    onAllow: () -> Unit,
    onDeny: () -> Unit,
) {
    Card(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 6.dp),
        colors = CardDefaults.cardColors(
            containerColor = MaterialTheme.colorScheme.secondaryContainer,
        ),
    ) {
        Column(modifier = Modifier.padding(12.dp)) {
            Text(stringResource(R.string.nui_tool_permission), fontWeight = FontWeight.SemiBold)
            Text(approval.name, style = MaterialTheme.typography.labelMedium)
            Spacer(Modifier.height(6.dp))
            Text(
                approval.arguments,
                style = MaterialTheme.typography.bodySmall,
                fontFamily = FontFamily.Monospace,
                maxLines = 6,
            )
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = onAllow) { Text(stringResource(R.string.nui_allow)) }
                OutlinedButton(onClick = onDeny) { Text(stringResource(R.string.nui_deny)) }
            }
        }
    }
}

@Composable
fun AskUserCard(
    prompt: SocketAskUser,
    selections: Map<String, SocketAskUserOption>,
    otherAnswers: Map<String, String>,
    onSelect: (String, SocketAskUserOption) -> Unit,
    onOther: (String, String) -> Unit,
    onSubmit: () -> Unit,
    onCancel: () -> Unit,
) {
    Card(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 6.dp),
        colors = CardDefaults.cardColors(
            containerColor = MaterialTheme.colorScheme.primaryContainer,
        ),
    ) {
        Column(modifier = Modifier.padding(12.dp)) {
            Text(stringResource(R.string.nui_input_requested), fontWeight = FontWeight.SemiBold)
            prompt.questions.forEach { question ->
                Spacer(Modifier.height(8.dp))
                if (question.header.isNotEmpty()) {
                    Text(question.header, style = MaterialTheme.typography.labelMedium)
                }
                Text(question.question, style = MaterialTheme.typography.bodyMedium)
                question.options.forEach { option ->
                    val selected = selections[question.id] == option
                    OutlinedButton(
                        onClick = { onSelect(question.id, option) },
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(top = 4.dp),
                        shape = RoundedCornerShape(8.dp),
                    ) {
                        Column(modifier = Modifier.fillMaxWidth()) {
                            Text(
                                (if (selected) "✓ " else "") + option.label,
                                fontWeight = if (selected) FontWeight.SemiBold
                                else FontWeight.Normal,
                            )
                            if (option.description.isNotEmpty()) {
                                Text(
                                    option.description,
                                    style = MaterialTheme.typography.bodySmall,
                                )
                            }
                        }
                    }
                }
                if (prompt.allowOther) {
                    OutlinedTextField(
                        value = otherAnswers[question.id].orEmpty(),
                        onValueChange = { onOther(question.id, it) },
                        label = { Text(stringResource(R.string.nui_other_answer)) },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                    )
                }
            }
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = onSubmit) { Text(stringResource(R.string.nui_submit)) }
                TextButton(onClick = onCancel) { Text(stringResource(R.string.nui_cancel)) }
            }
        }
    }
}
