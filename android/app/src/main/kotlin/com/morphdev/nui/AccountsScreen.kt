package com.morphdev.nui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.NuiCenteredContent
import com.morphdev.nui.ui.nuiPointer

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AccountsScreen(model: NuiViewModel) {
    val colors = LocalNuiColors.current
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Accounts") },
                navigationIcon = {
                    IconButton(onClick = model::closeAccounts) {
                        Icon(
                            Icons.AutoMirrored.Rounded.ArrowBack,
                            contentDescription = "Back",
                        )
                    }
                },
                actions = {
                    IconButton(onClick = model::beginAddConnection) {
                        Icon(Icons.Rounded.Add, contentDescription = "Add connection")
                    }
                },
            )
        },
    ) { padding ->
        NuiCenteredContent(modifier = Modifier.padding(padding)) {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
            ) {
                items(model.savedAccounts, key = { it.id }) { account ->
                    val profile = model.savedConnections.firstOrNull {
                        it.id == account.connectionId
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .nuiPointer().clickable { model.activateAccount(account.id) }
                            .padding(horizontal = 18.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                account.label,
                                fontSize = 16.sp,
                                fontWeight = FontWeight.Medium,
                                color = colors.text,
                            )
                            Text(
                                profile?.baseUrl ?: "Saved account",
                                fontSize = 12.sp,
                                color = colors.textMuted,
                            )
                        }
                        if (model.account?.id == account.id) {
                            Icon(
                                Icons.Rounded.Check,
                                contentDescription = "Active",
                                tint = colors.accent,
                            )
                        }
                    }
                }
                if (model.savedAccounts.isEmpty()) {
                    item {
                        Text(
                            "No saved accounts.",
                            modifier = Modifier.padding(18.dp),
                            color = colors.textMuted,
                        )
                    }
                }
            }
        }
    }
}
