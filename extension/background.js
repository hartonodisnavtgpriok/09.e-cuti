chrome.action.onClicked.addListener(() => {
  chrome.tabs.create({ url: 'https://09e-cuti-disnav.vercel.app/' }).catch(error => {
    console.error('Gagal membuka e-Cuti:', error);
  });
});
